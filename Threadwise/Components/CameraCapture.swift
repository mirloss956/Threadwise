import PhotosUI
import SwiftUI
import UIKit

/// 包裝 UIImagePickerController 以在 App 內直接拍照
struct CameraCapture: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraCapture

        init(_ parent: CameraCapture) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onCapture(image)
            } else {
                parent.onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

/// 可重用的「拍照 / 從相簿選擇」按鈕，統一處理相機與相簿照片的讀取與壓縮
struct PhotoSourcePicker<Content: View>: View {
    var isLoading: Binding<Bool> = .constant(false)
    var onImageData: (Data) async -> Void
    var onError: ((String) -> Void)? = nil
    @ViewBuilder var label: () -> Content

    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotosPicker = false

    private var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Menu {
            if isCameraAvailable {
                Button {
                    showCamera = true
                } label: {
                    Label("拍照", systemImage: "camera")
                }
            }
            Button {
                showPhotosPicker = true
            } label: {
                Label("從相簿選擇", systemImage: "photo.on.rectangle")
            }
        } label: {
            label()
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture(
                onCapture: { image in
                    showCamera = false
                    Task { await handleCaptured(image) }
                },
                onCancel: { showCamera = false }
            )
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            Task { await loadFromLibrary(item) }
        }
    }

    private func handleCaptured(_ image: UIImage) async {
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else {
            onError?(ImageError.unreadable.errorDescription ?? String(localized: "照片讀取失敗，請重新選擇。"))
            return
        }
        isLoading.wrappedValue = true
        defer { isLoading.wrappedValue = false }
        do {
            let compressed = try ImageService.compress(jpeg)
            await onImageData(compressed)
        } catch {
            onError?(error.localizedDescription)
        }
    }

    private func loadFromLibrary(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        isLoading.wrappedValue = true
        defer { isLoading.wrappedValue = false }
        do {
            let data = try await ImageService.load(item)
            await onImageData(data)
        } catch {
            onError?(error.localizedDescription)
        }
        photoItem = nil
    }
}

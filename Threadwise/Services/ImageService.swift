import PhotosUI
import SwiftUI
import UIKit

enum ImageError: LocalizedError {
    case unreadable

    var errorDescription: String? { "照片讀取失敗，請重新選擇。" }
}

enum ImageService {
    static func load(_ item: PhotosPickerItem) async throws -> Data {
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw ImageError.unreadable
        }
        return try compress(data)
    }

    /// 縮到長邊 1600px 並轉 JPEG，控制上傳與儲存大小
    static func compress(_ data: Data) throws -> Data {
        guard let image = UIImage(data: data) else { throw ImageError.unreadable }
        let longest = max(image.size.width, image.size.height)
        let ratio = min(1, Constants.maxImageDimension / max(longest, 1))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.8) else { throw ImageError.unreadable }
        return jpeg
    }
}

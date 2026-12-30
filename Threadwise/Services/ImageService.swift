import CoreImage
import CoreImage.CIFilterBuiltins
import CoreML
import CoreVideo
import CryptoKit
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import Vision

enum ImageError: LocalizedError {
    case unreadable

    var errorDescription: String? { String(localized: "照片讀取失敗，請重新選擇。") }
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

    /// 產生給 AI 比對用的小縮圖（長邊 Constants.wardrobeThumbnailDimension、JPEG）。
    /// 用 ImageIO 直接縮圖，不必完整解碼原圖；同一張圖（以 key 區分）會用記憶體快取。
    /// 可在背景執行緒呼叫。
    static func matchingThumbnail(from data: Data, key: String) -> Data? {
        if let cached = thumbnailCache.object(forKey: key as NSString) { return cached as Data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Constants.wardrobeThumbnailDimension,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: Constants.wardrobeThumbnailQuality)
        else { return nil }
        thumbnailCache.setObject(jpeg as NSData, forKey: key as NSString)
        return jpeg
    }

    private static let thumbnailCache = NSCache<NSString, NSData>()

    /// 讀取記憶體快取中的去背圖片，避免重複閃爍
    static func cachedCutout(for data: Data, strength: Int = 0) -> UIImage? {
        cutoutMemoryCache.object(forKey: cacheKey(for: data, strength: strength) as NSString)
    }

    /// 使用 Vision 移除衣物照片背景並做遮罩後處理，失敗或結果可疑時回傳 nil，由呼叫端降級顯示原圖
    /// strength：0 預設、1 嚴格、2 最嚴格，不同強度各自快取，原圖資料不會被改動
    static func cutoutImage(for data: Data, strength: Int = 0) async -> UIImage? {
        let key = cacheKey(for: data, strength: strength)
        if let cached = cutoutMemoryCache.object(forKey: key as NSString) {
            return cached
        }
        let image = await GarmentCutoutCache.shared.cutout(for: data, key: key, strength: strength)
        if let image {
            cutoutMemoryCache.setObject(image, forKey: key as NSString)
        }
        return image
    }

    private static let cutoutMemoryCache = NSCache<NSString, UIImage>()

    private static func cacheKey(for data: Data, strength: Int) -> String {
        let digest = SHA256.hash(data: data)
        // v7：加入 Core ML 去背模型（舊版快取全部作廢）
        return "v7_s\(max(0, min(2, strength)))_" + digest.map { String(format: "%02x", $0) }.joined()
    }
}

private actor GarmentCutoutCache {
    static let shared = GarmentCutoutCache()

    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let ciContext = CIContext()

    private var cacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("GarmentCutouts", isDirectory: true)
    }

    func cutout(for data: Data, key: String, strength: Int) async -> UIImage? {
        if let diskImage = loadFromDisk(key: key) {
            return diskImage
        }

        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let task = Task.detached(priority: .userInitiated) { [ciContext] () -> UIImage? in
            Self.generateCutout(from: data, ciContext: ciContext, strength: strength)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil

        if let result {
            saveToDisk(image: result, key: key)
        }
        return result
    }

    private func fileURL(for key: String) -> URL? {
        cacheDirectory?.appendingPathComponent("\(key).png")
    }

    private func loadFromDisk(key: String) -> UIImage? {
        guard let url = fileURL(for: key),
              let pngData = try? Data(contentsOf: url) else {
            return nil
        }
        return UIImage(data: pngData)
    }

    private func saveToDisk(image: UIImage, key: String) {
        guard let directory = cacheDirectory,
              let url = fileURL(for: key),
              let pngData = image.pngData() else {
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? pngData.write(to: url, options: .atomic)
    }

    /// 去背主流程：Vision 前景遮罩（失敗時改用背景色彩模型）→ 遮罩後處理 → 合成 → 裁切。
    /// strength 越大代表越積極地削掉邊緣殘留（0 預設、1 嚴格、2 最嚴格）。
    private static func generateCutout(from data: Data, ciContext: CIContext, strength: Int) -> UIImage? {
        guard let uiImage = UIImage(data: data),
              let rawCI = CIImage(image: uiImage) else {
            return nil
        }

        let orientation = CGImagePropertyOrientation(uiImage.imageOrientation)
        let orientedCI = orientation == .up ? rawCI : rawCI.oriented(orientation)
        let normalizedCI = orientedCI.transformed(
            by: CGAffineTransform(
                translationX: -orientedCI.extent.origin.x,
                y: -orientedCI.extent.origin.y
            )
        )

        // 工作解析度上限（長邊），數值越大邊緣越細緻但越耗時
        let longest = max(normalizedCI.extent.width, normalizedCI.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, CutoutParameters.maxWorkingDimension / longest)
        let workingImage = scale < 1
            ? normalizedCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : normalizedCI

        guard let workingCG = ciContext.createCGImage(workingImage, from: workingImage.extent) else {
            return nil
        }
        let width = workingCG.width
        let height = workingCG.height

        var mask: [UInt8]?

        let foregroundRequest = VNGenerateForegroundInstanceMaskRequest()
        let faceRequest = VNDetectFaceRectanglesRequest()
        let poseRequest = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: workingCG, options: [:])

        if let _ = try? handler.perform([foregroundRequest]),
           let result = foregroundRequest.results?.first,
           !result.allInstances.isEmpty {
            try? handler.perform([faceRequest, poseRequest])
            let faces = (faceRequest.results ?? []).map(\.boundingBox)
            let pose = poseRequest.results?.first

            // 多個前景物體時，只保留主要衣物主體，捨棄旁邊的雜物或配件
            let targetInstances = primaryClothingInstances(
                from: result,
                handler: handler,
                faces: faces
            )

            if !targetInstances.isEmpty,
               let maskPixelBuffer = try? result.generateScaledMaskForImage(
                   forInstances: targetInstances,
                   from: handler
               ) {
                let rawMask = CIImage(cvPixelBuffer: maskPixelBuffer)
                let maskScaleX = workingImage.extent.width / max(rawMask.extent.width, 1)
                let maskScaleY = workingImage.extent.height / max(rawMask.extent.height, 1)
                let alignedMask = rawMask
                    .transformed(by: CGAffineTransform(
                        translationX: -rawMask.extent.origin.x,
                        y: -rawMask.extent.origin.y
                    ))
                    .transformed(by: CGAffineTransform(scaleX: maskScaleX, y: maskScaleY))

                let blend = CIFilter.blendWithMask()
                blend.inputImage = workingImage
                blend.backgroundImage = CIImage.empty()
                blend.maskImage = alignedMask
                if let outputImage = blend.outputImage,
                   let renderedCG = ciContext.createCGImage(outputImage, from: workingImage.extent) {
                    // 人物穿搭照：先移除頭、手、鞋等非衣物區域
                    let cleaned = removeNonClothingParts(
                        from: renderedCG,
                        faces: faces,
                        pose: pose
                    ) ?? renderedCG
                    // 若去除人物部位後面積驟降（超過一半），視為誤刪，改用未處理的遮罩
                    let rawAlpha = CutoutRefiner.alphaChannel(of: renderedCG)
                    let cleanedAlpha = cleaned.width == width && cleaned.height == height
                        ? CutoutRefiner.alphaChannel(of: cleaned) : nil
                    if let rawAlpha, let cleanedAlpha,
                       CutoutRefiner.foregroundCount(cleanedAlpha) * 2
                        >= CutoutRefiner.foregroundCount(rawAlpha) {
                        mask = cleanedAlpha
                    } else if let rawAlpha, rawAlpha.count == width * height {
                        mask = rawAlpha
                    }
                }
            }
        }

        let parameters = CutoutParameters.forStrength(strength, shortSide: min(width, height))

        /// 遮罩 → 保守後處理（含安全網）→ 合成 → 裁切；遮罩不可信時回傳 nil，換下一種方法
        func finish(_ raw: [UInt8]) -> UIImage? {
            guard let refined = CutoutRefiner.refine(
                      mask: raw, width: width, height: height, parameters: parameters
                  ),
                  let composed = CutoutRefiner.compose(source: workingCG, alpha: refined) else {
                return nil
            }
            return trimTransparentBounds(of: composed) ?? UIImage(cgImage: composed)
        }

        // 方法順序：1. Vision 前景遮罩（真機；模擬器上多半不可用，會靜默略過）
        //          2. 內建 Core ML 顯著物件模型（U²-Netp，模擬器與真機皆可，離線）
        //          3. 邊緣色彩規則（最後後援，容易殘留紋理背景）
        //          皆失敗 → 回傳 nil，畫面顯示完整原圖
        if let visionMask = mask {
            let cleaned = CutoutRefiner.removeSecondaryBackground(mask: visionMask, source: workingCG, strength: strength)
            if let image = finish(cleaned) { return image }
        }
        if let modelMask = CoreMLSaliency.mask(for: workingCG, width: width, height: height),
           let image = finish(modelMask) {
            return image
        }
        if let colorMask = CutoutRefiner.backgroundModelMask(from: workingCG, strength: strength) {
            let cleaned = CutoutRefiner.removeSecondaryBackground(mask: colorMask, source: workingCG, strength: strength)
            if let image = finish(cleaned) { return image }
        }
        return nil
    }

    /// 挑選最可能是主要衣物的實例，排除人臉獨立區塊與體積過小的旁物
    private static func primaryClothingInstances(
        from observation: VNInstanceMaskObservation,
        handler: VNImageRequestHandler,
        faces: [CGRect]
    ) -> IndexSet {
        let instances = observation.allInstances
        guard instances.count > 1 else { return instances }

        struct Candidate {
            let index: Int
            let area: Int
            let centerDistance: CGFloat
        }

        var candidates: [Candidate] = []
        for idx in instances {
            guard let buffer = try? observation.generateMask(forInstances: IndexSet(integer: idx)) else {
                continue
            }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

            let w = CVPixelBufferGetWidth(buffer)
            let h = CVPixelBufferGetHeight(buffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
                continue
            }

            var count = 0
            var sumX = 0.0
            var sumY = 0.0
            var faceOverlapCount = 0

            for y in 0..<h {
                let row = base + y * bytesPerRow
                let normY = 1.0 - (Double(y) + 0.5) / Double(h)
                for x in 0..<w where row[x] > 127 {
                    count += 1
                    let normX = (Double(x) + 0.5) / Double(w)
                    sumX += normX
                    sumY += normY
                    if faces.contains(where: { $0.contains(CGPoint(x: normX, y: normY)) }) {
                        faceOverlapCount += 1
                    }
                }
            }

            guard count > 0 else { continue }
            // 若該物件超過 45% 落在人臉區域內，視為非衣物主體並捨棄
            if Double(faceOverlapCount) / Double(count) > 0.45 {
                continue
            }
            let cx = sumX / Double(count)
            let cy = sumY / Double(count)
            let dist = hypot(cx - 0.5, cy - 0.5)
            candidates.append(Candidate(index: idx, area: count, centerDistance: dist))
        }

        guard let primary = candidates.max(by: { lhs, rhs in
            let lhsScore = Double(lhs.area) * (1.15 - min(0.35, lhs.centerDistance))
            let rhsScore = Double(rhs.area) * (1.15 - min(0.35, rhs.centerDistance))
            return lhsScore < rhsScore
        }) else {
            return instances
        }

        // 只保留主要衣物（以及同屬大面積上下裝件、至少占主體 35% 以上的區塊），其餘小物捨棄
        var selected = IndexSet(integer: primary.index)
        for candidate in candidates where candidate.area * 100 >= primary.area * 35 {
            selected.insert(candidate.index)
        }
        return selected
    }

    /// 若照片包含人物穿戴，移除頭部與鞋履區域，並僅保留最大連通衣物區塊
    private static func removeNonClothingParts(
        from cgImage: CGImage,
        faces: [CGRect],
        pose: VNHumanBodyPoseObservation?
    ) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        let totalPixels = width * height
        guard width > 0, height > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: totalPixels * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // 1. 移除人臉／頭部以上非衣物區域
        var headCutTopY: Int?
        if let neck = try? pose?.recognizedPoint(.neck), neck.confidence > 0.3 {
            let neckTopY = Int((1.0 - neck.location.y) * CGFloat(height))
            headCutTopY = max(0, min(height, neckTopY))
        } else if let lowestFaceMinY = faces.map(\.minY).min() {
            let chinNormY = max(0, lowestFaceMinY - 0.03)
            headCutTopY = max(0, min(height, Int((1.0 - chinNormY) * CGFloat(height))))
        }

        if let cutY = headCutTopY, cutY > 0, cutY < Int(Double(height) * 0.65) {
            for y in 0..<cutY {
                let rowOffset = y * width * 4
                for x in 0..<width {
                    let o = rowOffset + x * 4
                    pixels[o] = 0
                    pixels[o + 1] = 0
                    pixels[o + 2] = 0
                    pixels[o + 3] = 0
                }
            }
        }

        // 2. 若偵測到腳踝，移除腳踝以下鞋履／地面區域
        let ankleYs = [
            try? pose?.recognizedPoint(.leftAnkle),
            try? pose?.recognizedPoint(.rightAnkle)
        ]
        .compactMap { $0 }
        .filter { $0.confidence > 0.3 }
        .map { Int((1.0 - $0.location.y) * CGFloat(height)) }

        if let minAnkleY = ankleYs.min(), minAnkleY > Int(Double(height) * 0.45), minAnkleY < height {
            for y in minAnkleY..<height {
                let rowOffset = y * width * 4
                for x in 0..<width {
                    let o = rowOffset + x * 4
                    pixels[o] = 0
                    pixels[o + 1] = 0
                    pixels[o + 2] = 0
                    pixels[o + 3] = 0
                }
            }
        }

        // 3. 清除即使與衣物相連、仍明確屬於人物的臉與手部。
        //    單靠 instance mask 無法區分「穿著的衣服」與「穿衣的人」，
        //    因此只移除高信心的人體關節附近，不侵蝕袖口或衣物主體。
        clearDetectedBodyParts(in: &pixels, width: width, height: height, faces: faces, pose: pose)

        // 4. 僅保留最大連通衣物區塊，捨棄周圍零散雜物與配件。
        keepLargestForegroundComponent(in: &pixels, width: width, height: height)
        return context.makeImage()
    }

    private static func clearDetectedBodyParts(
        in pixels: inout [UInt8],
        width: Int,
        height: Int,
        faces: [CGRect],
        pose: VNHumanBodyPoseObservation?
    ) {
        func clearEllipse(center: CGPoint, radiusX: CGFloat, radiusY: CGFloat) {
            let minX = max(0, Int(center.x - radiusX))
            let maxX = min(width - 1, Int(center.x + radiusX))
            let minY = max(0, Int(center.y - radiusY))
            let maxY = min(height - 1, Int(center.y + radiusY))

            guard minX <= maxX, minY <= maxY else { return }

            for y in minY...maxY {
                for x in minX...maxX {
                    let normalizedX = (CGFloat(x) - center.x) / max(radiusX, 1)
                    let normalizedY = (CGFloat(y) - center.y) / max(radiusY, 1)
                    guard normalizedX * normalizedX + normalizedY * normalizedY <= 1 else { continue }

                    let offset = (y * width + x) * 4
                    pixels[offset] = 0
                    pixels[offset + 1] = 0
                    pixels[offset + 2] = 0
                    pixels[offset + 3] = 0
                }
            }
        }

        // Vision 座標原點在左下角，CGImage 像素原點在左上角。
        for face in faces {
            let faceCenter = CGPoint(
                x: face.midX * CGFloat(width),
                y: (1 - face.midY) * CGFloat(height)
            )
            clearEllipse(
                center: faceCenter,
                radiusX: max(8, face.width * CGFloat(width) * 0.62),
                radiusY: max(8, face.height * CGFloat(height) * 0.68)
            )
        }

        let wristPoints: [VNRecognizedPoint?] = [
            try? pose?.recognizedPoint(.leftWrist),
            try? pose?.recognizedPoint(.rightWrist)
        ]

        for point in wristPoints.compactMap({ $0 }).filter({ $0.confidence > 0.45 }) {
            clearEllipse(
                center: CGPoint(
                    x: point.location.x * CGFloat(width),
                    y: (1 - point.location.y) * CGFloat(height)
                ),
                radiusX: max(7, CGFloat(width) * 0.035),
                radiusY: max(7, CGFloat(height) * 0.035)
            )
        }
    }

    /// 連通元件分析：僅保留面積最大的衣物主體，清掉旁邊不屬於衣服的孤立物件
    private static func keepLargestForegroundComponent(
        in pixels: inout [UInt8],
        width: Int,
        height: Int
    ) {
        let totalPixels = width * height
        var componentIDs = [Int32](repeating: -1, count: totalPixels)
        var componentSizes: [Int] = []
        var queue = [Int]()
        queue.reserveCapacity(totalPixels / 8)

        var currentID: Int32 = 0
        for start in 0..<totalPixels {
            guard componentIDs[start] == -1, pixels[start * 4 + 3] > 20 else { continue }
            componentIDs[start] = currentID
            queue.removeAll(keepingCapacity: true)
            queue.append(start)

            var head = 0
            while head < queue.count {
                let curr = queue[head]
                head += 1
                let cx = curr % width
                let cy = curr / width

                let neighbors = [
                    cx > 0 ? curr - 1 : -1,
                    cx + 1 < width ? curr + 1 : -1,
                    cy > 0 ? curr - width : -1,
                    cy + 1 < height ? curr + width : -1
                ]

                for next in neighbors where next >= 0 && componentIDs[next] == -1 && pixels[next * 4 + 3] > 20 {
                    componentIDs[next] = currentID
                    queue.append(next)
                }
            }

            componentSizes.append(queue.count)
            currentID += 1
        }

        guard componentSizes.count > 1,
              let largestSize = componentSizes.max(),
              let largestIndex = componentSizes.firstIndex(of: largestSize) else {
            return
        }

        let keepID = Int32(largestIndex)
        for idx in 0..<totalPixels where componentIDs[idx] != keepID {
            let o = idx * 4
            pixels[o] = 0
            pixels[o + 1] = 0
            pixels[o + 2] = 0
            pixels[o + 3] = 0
        }
    }

    /// 裁掉去背後多餘的透明留白，讓衣物能貼齊衣架懸掛
    private static func trimTransparentBounds(of cgImage: CGImage) -> UIImage? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        var opaqueCount = 0

        for y in 0..<height {
            let rowOffset = y * width * 4
            for x in 0..<width {
                let alpha = pixels[rowOffset + x * 4 + 3]
                if alpha > 20 {
                    opaqueCount += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        // 若主體面積過小（小於原圖 3%），視為誤判並降級顯示原圖
        guard minX <= maxX, minY <= maxY, opaqueCount * 33 > width * height else {
            return nil
        }

        let padX = max(4, Int(Double(maxX - minX + 1) * 0.03))
        let padY = max(4, Int(Double(maxY - minY + 1) * 0.03))

        let cropLeft = max(0, minX - padX)
        let cropTop = max(0, minY - padY)
        let cropRight = min(width - 1, maxX + padX)
        let cropBottom = min(height - 1, maxY + padY)

        let cropRect = CGRect(
            x: cropLeft,
            y: cropTop,
            width: cropRight - cropLeft + 1,
            height: cropBottom - cropTop + 1
        )

        guard let fullImage = context.makeImage(),
              let croppedCG = fullImage.cropping(to: cropRect) else {
            return nil
        }
        return UIImage(cgImage: croppedCG)
    }
}

private extension CGImagePropertyOrientation {
    init(_ uiOrientation: UIImage.Orientation) {
        switch uiOrientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - 去背參數與遮罩後處理

/// 去背可調參數。想微調效果時只需改這裡的預設值。
/// 所有半徑都以「圖片短邊的比例」表示，再換算成像素，避免高解析度圖半徑過大或過小。
struct CutoutParameters {
    /// 工作解析度（長邊像素）。越大邊緣越細，但越慢、越耗記憶體。
    static let maxWorkingDimension: CGFloat = 1200

    /// 形態學開運算半徑：先侵蝕再膨脹，移除與衣物相連的細碎殘渣
    var openRadius: Int
    /// 形態學閉運算半徑：先膨脹再侵蝕，補起衣物內部細縫
    var closeRadius: Int
    /// 最後再向內縮的像素數，用來吃掉邊緣殘留的背景色
    var erodePixels: Int
    /// 邊緣羽化半徑（像素）
    var featherRadius: Int
    /// 面積小於「最大連通區域 × 此比例」的區塊視為碎片丟棄（保守的小值，避免刪掉分離的衣物區塊）
    var minComponentRatio: Double
    /// 內部小洞（占主體面積比例低於此值）視為誤判並填滿；大洞（如包包提把、鏤空）保留
    var maxHoleRatio: Double
    /// 主體涵蓋率合理範圍，超出視為去背失敗（顯示原圖）
    var minCoverage: Double
    var maxCoverage: Double
    /// 後處理後面積至少要保留原遮罩的這個比例，否則放棄後處理、退回原遮罩
    var minAreaRetention: Double
    /// 最大連通區域至少占主體的這個比例，否則視為遮罩破碎不可信
    var minLargestShare: Double

    /// 0 = 預設，1 = 嚴格，2 = 最嚴格（使用者按「重新去背」逐級提高）；shortSide 為圖片短邊像素
    static func forStrength(_ strength: Int, shortSide: Int) -> CutoutParameters {
        let s = Double(max(0, min(2, strength)))
        func px(_ fraction: Double) -> Int { max(1, Int((Double(shortSide) * fraction).rounded())) }
        return CutoutParameters(
            openRadius: px(0.0015 * (1 + 0.5 * s)),
            closeRadius: px(0.0015),
            erodePixels: px(0.0008 * (1 + s)),
            featherRadius: px(0.0008),
            minComponentRatio: 0.05,
            maxHoleRatio: 0.004,
            minCoverage: 0.04,
            maxCoverage: 0.93,
            minAreaRetention: 0.7,
            minLargestShare: 0.35
        )
    }
}

/// 對 8-bit 遮罩（0 / 255 為主）做形態學、連通區域、填洞與羽化。全部在背景執行緒、純陣列運算。
enum CutoutRefiner {
    static func alphaChannel(of cgImage: CGImage) -> [UInt8]? {
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        var alpha = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { alpha[i] = pixels[i * 4 + 3] }
        return alpha
    }

    /// 後處理主流程；回傳 nil 代表遮罩不可信，呼叫端應降級顯示原圖。
    /// 安全網：後處理若讓面積掉太多或使遮罩破碎，就放棄後處理、退回處理前的遮罩。
    static func refine(mask: [UInt8], width: Int, height: Int, parameters p: CutoutParameters) -> [UInt8]? {
        let total = width * height
        guard mask.count == total, total > 0 else { return nil }

        let initial = mask.map { $0 > 127 ? UInt8(255) : UInt8(0) }
        let initialFG = foregroundCount(initial)
        guard initialFG > 0 else { return nil }
        // 原遮罩本身就不可信（太小、幾乎整張圖、或非常破碎）→ 顯示原圖
        guard isPlausible(initial, width, height, p) else { return nil }

        var m = initial
        if p.openRadius > 0 {
            m = dilate(erode(m, width, height, p.openRadius), width, height, p.openRadius)
        }
        keepSignificantComponents(&m, width, height, ratio: p.minComponentRatio)
        if p.closeRadius > 0 {
            m = erode(dilate(m, width, height, p.closeRadius), width, height, p.closeRadius)
        }
        fillSmallHoles(&m, width, height, maxRatio: p.maxHoleRatio)
        if p.erodePixels > 0 {
            m = erode(m, width, height, p.erodePixels)
        }
        keepSignificantComponents(&m, width, height, ratio: p.minComponentRatio)

        let finalFG = foregroundCount(m)
        let lostTooMuch = Double(finalFG) < Double(initialFG) * p.minAreaRetention
        if lostTooMuch || !isPlausible(m, width, height, p) {
            m = initial
        }

        return p.featherRadius > 0 ? boxBlur(m, width, height, p.featherRadius) : m
    }

    static func foregroundCount(_ m: [UInt8]) -> Int {
        m.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
    }

    /// 涵蓋率合理，且最大連通區域占主體夠大
    static func isPlausible(_ m: [UInt8], _ w: Int, _ h: Int, _ p: CutoutParameters) -> Bool {
        let fg = foregroundCount(m)
        let coverage = Double(fg) / Double(max(1, w * h))
        guard fg > 0, coverage >= p.minCoverage, coverage <= p.maxCoverage else { return false }
        return largestComponentSize(m, w, h) * 100 >= Int(p.minLargestShare * 100) * fg
    }

    static func largestComponentSize(_ m: [UInt8], _ w: Int, _ h: Int) -> Int {
        let n = w * h
        var seen = [Bool](repeating: false, count: n)
        var queue = [Int]()
        var best = 0
        for s in 0..<n where m[s] > 0 && !seen[s] {
            seen[s] = true
            queue.removeAll(keepingCapacity: true)
            queue.append(s)
            var head = 0
            while head < queue.count {
                let c = queue[head]; head += 1
                let x = c % w, y = c / w
                if x > 0, m[c - 1] > 0, !seen[c - 1] { seen[c - 1] = true; queue.append(c - 1) }
                if x + 1 < w, m[c + 1] > 0, !seen[c + 1] { seen[c + 1] = true; queue.append(c + 1) }
                if y > 0, m[c - w] > 0, !seen[c - w] { seen[c - w] = true; queue.append(c - w) }
                if y + 1 < h, m[c + w] > 0, !seen[c + w] { seen[c + w] = true; queue.append(c + w) }
            }
            best = max(best, queue.count)
        }
        return best
    }

    /// 用原圖 RGB 搭配精修後的 alpha 合成（避免被擴張回來的像素變成黑邊）
    static func compose(source: CGImage, alpha: [UInt8]) -> CGImage? {
        let w = source.width, h = source.height
        guard alpha.count == w * h else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in 0..<(w * h) {
            let a = Int(alpha[i])
            let o = i * 4
            pixels[o] = UInt8(Int(pixels[o]) * a / 255)
            pixels[o + 1] = UInt8(Int(pixels[o + 1]) * a / 255)
            pixels[o + 2] = UInt8(Int(pixels[o + 2]) * a / 255)
            pixels[o + 3] = UInt8(a)
        }
        return ctx.makeImage()
    }

    // MARK: 背景色彩模型（Vision 不可用時的備援）

    /// 取圖片邊緣一圈像素做 k-means 得到數種「背景色」，再由邊緣向內填充相近色。
    /// 保守設計：只有「同時出現在至少三條邊」的顏色才算背景（衣物貼邊只會出現在一兩條邊），
    /// 容許色差偏小，且結果必須像一件位於畫面中央的衣物；抓不準就回傳 nil，由畫面顯示原圖。
    /// 回傳前景遮罩（255 = 衣物）。
    static func backgroundModelMask(from cgImage: CGImage, strength: Int) -> [UInt8]? {
        let w = cgImage.width, h = cgImage.height
        guard w > 32, h > 32 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let band = max(3, min(w, h) / 40)
        var samples: [SIMD3<Float>] = []
        var sides: [Int] = []   // 0 左 1 右 2 上 3 下（取最近的一邊）
        for y in 0..<h {
            for x in 0..<w where x < band || x >= w - band || y < band || y >= h - band {
                guard (x + y) % 2 == 0 else { continue }
                let o = (y * w + x) * 4
                samples.append(SIMD3(Float(px[o]), Float(px[o + 1]), Float(px[o + 2])))
                let dists = [x, w - 1 - x, y, h - 1 - y]
                sides.append(dists.firstIndex(of: dists.min() ?? 0) ?? 0)
            }
        }
        guard samples.count > 50 else { return nil }

        let (clusters, assign) = kMeans(samples, k: 4, iterations: 8)
        var sideTotals = [Int](repeating: 0, count: 4)
        for sd in sides { sideTotals[sd] += 1 }

        let boost = Float(1 + 0.15 * Double(max(0, min(2, strength))))
        var models: [(center: SIMD3<Float>, tol: Float)] = []
        for (ci, c) in clusters.enumerated() {
            var perSide = [Int](repeating: 0, count: 4)
            for (i, a) in assign.enumerated() where a == ci { perSide[sides[i]] += 1 }
            let sidesCovered = (0..<4).filter {
                sideTotals[$0] > 0 && Double(perSide[$0]) / Double(sideTotals[$0]) >= 0.15
            }.count
            guard sidesCovered >= 3 else { continue }
            models.append((c.center, min(42, max(22, 1.8 * c.radius)) * boost))
        }
        guard !models.isEmpty else { return nil }

        @inline(__always) func isBackgroundColor(_ i: Int) -> Bool {
            let o = i * 4
            let v = SIMD3<Float>(Float(px[o]), Float(px[o + 1]), Float(px[o + 2]))
            for m in models {
                let d = v - m.center
                if (d * d).sum().squareRoot() <= m.tol { return true }
            }
            return false
        }

        var isBG = [Bool](repeating: false, count: w * h)
        var queue = [Int]()
        queue.reserveCapacity(w * h / 4)
        func seed(_ i: Int) {
            if !isBG[i], isBackgroundColor(i) { isBG[i] = true; queue.append(i) }
        }
        for x in 0..<w { seed(x); seed((h - 1) * w + x) }
        for y in 0..<h { seed(y * w); seed(y * w + w - 1) }

        // 相鄰像素色差上限：防止沿著緩慢漸層「滲漏」進衣物
        let maxStep: Float = 30
        var head = 0
        while head < queue.count {
            let cur = queue[head]; head += 1
            let cx = cur % w, cy = cur / w
            let co = cur * 4
            let cv = SIMD3<Float>(Float(px[co]), Float(px[co + 1]), Float(px[co + 2]))
            let neighbors = [
                cx > 0 ? cur - 1 : -1, cx + 1 < w ? cur + 1 : -1,
                cy > 0 ? cur - w : -1, cy + 1 < h ? cur + w : -1
            ]
            for n in neighbors where n >= 0 && !isBG[n] && isBackgroundColor(n) {
                let no = n * 4
                let nv = SIMD3<Float>(Float(px[no]), Float(px[no + 1]), Float(px[no + 2]))
                let d = nv - cv
                if (d * d).sum().squareRoot() <= maxStep {
                    isBG[n] = true
                    queue.append(n)
                }
            }
        }

        let mask = isBG.map { $0 ? UInt8(0) : UInt8(255) }
        return plausibleGarmentMask(mask, w, h) ? mask : nil
    }

    /// 備援遮罩的合理性：涵蓋率適中、重心靠近畫面中央、最大區塊占多數，且主體在外框內不太空洞
    static func plausibleGarmentMask(_ m: [UInt8], _ w: Int, _ h: Int) -> Bool {
        var count = 0, sx = 0.0, sy = 0.0
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            for x in 0..<w where m[y * w + x] > 0 {
                count += 1
                sx += Double(x); sy += Double(y)
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard count > 0 else { return false }
        let coverage = Double(count) / Double(w * h)
        guard coverage >= 0.08, coverage <= 0.85 else { return false }
        let cx = sx / Double(count) / Double(w)
        let cy = sy / Double(count) / Double(h)
        guard (0.25...0.75).contains(cx), (0.25...0.75).contains(cy) else { return false }
        let bboxArea = Double((maxX - minX + 1) * (maxY - minY + 1))
        guard Double(count) / bboxArea >= 0.25 else { return false }
        return largestComponentSize(m, w, h) * 100 >= 60 * count
    }

    private static func kMeans(
        _ pts: [SIMD3<Float>], k: Int, iterations: Int
    ) -> ([(center: SIMD3<Float>, radius: Float, count: Int)], [Int]) {
        // farthest-point 初始化，結果穩定且不需亂數
        var centers: [SIMD3<Float>] = [pts[0]]
        while centers.count < k {
            var best = pts[0], bestD: Float = -1
            for p in pts {
                let d = centers.map { c -> Float in let v = p - c; return (v * v).sum() }.min() ?? 0
                if d > bestD { bestD = d; best = p }
            }
            centers.append(best)
        }
        var assign = [Int](repeating: 0, count: pts.count)
        for _ in 0..<iterations {
            var sums = [SIMD3<Float>](repeating: .zero, count: k)
            var counts = [Int](repeating: 0, count: k)
            for (i, p) in pts.enumerated() {
                var bi = 0, bd = Float.greatestFiniteMagnitude
                for (ci, c) in centers.enumerated() {
                    let v = p - c
                    let d = (v * v).sum()
                    if d < bd { bd = d; bi = ci }
                }
                assign[i] = bi
                sums[bi] += p
                counts[bi] += 1
            }
            for ci in 0..<k where counts[ci] > 0 { centers[ci] = sums[ci] / Float(counts[ci]) }
        }
        var sq = [Float](repeating: 0, count: k)
        var cnt = [Int](repeating: 0, count: k)
        for (i, p) in pts.enumerated() {
            let v = p - centers[assign[i]]
            sq[assign[i]] += (v * v).sum()
            cnt[assign[i]] += 1
        }
        let clusters = (0..<k).map { ci in
            (center: centers[ci], radius: cnt[ci] > 0 ? (sq[ci] / Float(cnt[ci])).squareRoot() : Float(0), count: cnt[ci])
        }
        return (clusters, assign)
    }

    // MARK: 第二階段：殘留背景區塊清理

    /// 遮罩內若仍有一大塊顏色與「邊緣背景色」相同、且貼著畫面邊緣的區域（例如鞋子底下的木地板、
    /// 包包旁的毛皮地毯），而遮罩裡另有明顯不同色的主體，就把那塊區域去掉。
    /// 保守條件：主體色（與邊緣背景色不同）至少占 15%；被移除的面積不得超過遮罩的 60%；
    /// 若整件衣物都與邊緣色相近（例如衣物貼邊或與背景同色），不做任何事。
    static func removeSecondaryBackground(mask: [UInt8], source: CGImage, strength: Int) -> [UInt8] {
        let w = source.width, h = source.height
        guard mask.count == w * h, w > 32, h > 32 else { return mask }
        let fgTotal = foregroundCount(mask)
        guard fgTotal > 0 else { return mask }

        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return mask }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        @inline(__always) func rgb(_ i: Int) -> SIMD3<Float> {
            SIMD3(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2]))
        }

        // 邊緣背景色模型（任何占邊緣 3% 以上的顏色群；紋理背景會被分成多個相近的群）
        let band = max(3, min(w, h) / 40)
        var borderSamples: [SIMD3<Float>] = []
        for y in 0..<h {
            for x in 0..<w where x < band || x >= w - band || y < band || y >= h - band {
                if (x + y) % 2 == 0 { borderSamples.append(rgb(y * w + x)) }
            }
        }
        guard borderSamples.count > 50 else { return mask }
        let boost = Float(1 + 0.15 * Double(max(0, min(2, strength))))
        let borderModels = kMeans(borderSamples, k: 4, iterations: 8).0
            .filter { Double($0.count) / Double(borderSamples.count) >= 0.03 }
            .map { (center: $0.center, tol: min(45, max(24, 1.8 * $0.radius)) * boost) }
        guard !borderModels.isEmpty else { return mask }

        // 遮罩內像素分群，判斷哪些群與邊緣背景同色
        var fgSamples: [SIMD3<Float>] = []
        var counter = 0
        for i in 0..<(w * h) where mask[i] > 127 {
            counter += 1
            if counter % 3 == 0 { fgSamples.append(rgb(i)) }
        }
        guard fgSamples.count > 100 else { return mask }
        let fgClusters = kMeans(fgSamples, k: 4, iterations: 8).0
        let matchesBorder: [Bool] = fgClusters.map { c in
            borderModels.contains { m in
                let d = c.center - m.center
                return (d * d).sum().squareRoot() <= m.tol
            }
        }
        let distinctShare = zip(fgClusters, matchesBorder)
            .filter { !$0.1 }
            .reduce(0) { $0 + $1.0.count }
        guard Double(distinctShare) / Double(fgSamples.count) >= 0.15, matchesBorder.contains(true) else {
            return mask
        }

        var candidate = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) where mask[i] > 127 {
            let v = rgb(i)
            var best = 0
            var bestD = Float.greatestFiniteMagnitude
            for (ci, c) in fgClusters.enumerated() {
                let d = v - c.center
                let dd = (d * d).sum()
                if dd < bestD { bestD = dd; best = ci }
            }
            if matchesBorder[best] { candidate[i] = 255 }
        }
        let r = max(1, min(w, h) / 300)
        let smoothed = dilate(erode(candidate, w, h, r), w, h, r)

        let (labels, sizes) = labelComponents(smoothed, w, h)
        let minContact = max(6, min(w, h) / 50)
        var contact = [Int](repeating: 0, count: sizes.count)
        for i in 0..<(w * h) where labels[i] >= 0 {
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { contact[Int(labels[i])] += 1 }
        }
        var flagged = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) where labels[i] >= 0 {
            let id = Int(labels[i])
            if sizes[id] * 100 >= fgTotal * 3 / 2 && contact[id] >= minContact { flagged[i] = 255 }
        }
        guard flagged.contains(where: { $0 > 0 }) else { return mask }

        // 往外擴一點，吃掉被開運算縮掉的邊緣同色像素；只清除同色（candidate）像素
        let grown = dilate(flagged, w, h, r + 2)
        var out = mask
        var removed = 0
        for i in 0..<(w * h) where grown[i] > 0 && candidate[i] > 0 && out[i] > 127 {
            out[i] = 0
            removed += 1
        }
        // 安全網：移除超過 60% 的遮罩面積就不採用
        return removed * 100 <= fgTotal * 60 ? out : mask
    }

    static func labelComponents(_ m: [UInt8], _ w: Int, _ h: Int) -> ([Int32], [Int]) {
        let n = w * h
        var label = [Int32](repeating: -1, count: n)
        var sizes: [Int] = []
        var queue = [Int]()
        for s in 0..<n where m[s] > 0 && label[s] == -1 {
            let id = Int32(sizes.count)
            label[s] = id
            queue.removeAll(keepingCapacity: true)
            queue.append(s)
            var head = 0
            while head < queue.count {
                let c = queue[head]; head += 1
                let x = c % w, y = c / w
                if x > 0, m[c - 1] > 0, label[c - 1] == -1 { label[c - 1] = id; queue.append(c - 1) }
                if x + 1 < w, m[c + 1] > 0, label[c + 1] == -1 { label[c + 1] = id; queue.append(c + 1) }
                if y > 0, m[c - w] > 0, label[c - w] == -1 { label[c - w] = id; queue.append(c - w) }
                if y + 1 < h, m[c + w] > 0, label[c + w] == -1 { label[c + w] = id; queue.append(c + w) }
            }
            sizes.append(queue.count)
        }
        return (label, sizes)
    }

    // MARK: 形態學與連通區域

    /// 方形結構元素侵蝕（可分離，視界外忽略以免吃掉貼邊的衣物）
    static func erode(_ src: [UInt8], _ w: Int, _ h: Int, _ r: Int) -> [UInt8] {
        slide(src, w, h, r, takeMin: true)
    }

    static func dilate(_ src: [UInt8], _ w: Int, _ h: Int, _ r: Int) -> [UInt8] {
        slide(src, w, h, r, takeMin: false)
    }

    private static func slide(_ src: [UInt8], _ w: Int, _ h: Int, _ r: Int, takeMin: Bool) -> [UInt8] {
        var tmp = src
        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                var v = src[row + x]
                for dx in max(0, x - r)...min(w - 1, x + r) {
                    let s = src[row + dx]
                    v = takeMin ? min(v, s) : max(v, s)
                }
                tmp[row + x] = v
            }
        }
        var out = tmp
        for y in 0..<h {
            for x in 0..<w {
                var v = tmp[y * w + x]
                for dy in max(0, y - r)...min(h - 1, y + r) {
                    let s = tmp[dy * w + x]
                    v = takeMin ? min(v, s) : max(v, s)
                }
                out[y * w + x] = v
            }
        }
        return out
    }

    /// 連通區域標記：保留最大區域，以及面積達最大區域 ratio 以上者（例如分開的上下裝）
    private static func keepSignificantComponents(_ m: inout [UInt8], _ w: Int, _ h: Int, ratio: Double) {
        let n = w * h
        var label = [Int32](repeating: -1, count: n)
        var sizes: [Int] = []
        var queue = [Int]()
        queue.reserveCapacity(n / 8)
        for s in 0..<n where m[s] > 0 && label[s] == -1 {
            let id = Int32(sizes.count)
            label[s] = id
            queue.removeAll(keepingCapacity: true)
            queue.append(s)
            var head = 0
            while head < queue.count {
                let c = queue[head]; head += 1
                let x = c % w, y = c / w
                if x > 0, m[c - 1] > 0, label[c - 1] == -1 { label[c - 1] = id; queue.append(c - 1) }
                if x + 1 < w, m[c + 1] > 0, label[c + 1] == -1 { label[c + 1] = id; queue.append(c + 1) }
                if y > 0, m[c - w] > 0, label[c - w] == -1 { label[c - w] = id; queue.append(c - w) }
                if y + 1 < h, m[c + w] > 0, label[c + w] == -1 { label[c + w] = id; queue.append(c + w) }
            }
            sizes.append(queue.count)
        }
        guard let largest = sizes.max() else { return }
        let threshold = Double(largest) * ratio
        for i in 0..<n where m[i] > 0 && Double(sizes[Int(label[i])]) < threshold {
            m[i] = 0
        }
    }

    /// 填補主體內部的小洞；與影像邊界相連的背景與大面積鏤空（提把、環狀設計）不動
    private static func fillSmallHoles(_ m: inout [UInt8], _ w: Int, _ h: Int, maxRatio: Double) {
        let n = w * h
        let fg = m.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        let limit = max(8, Int(Double(fg) * maxRatio))
        var seen = [Bool](repeating: false, count: n)
        var queue = [Int]()
        for s in 0..<n where m[s] == 0 && !seen[s] {
            seen[s] = true
            queue.removeAll(keepingCapacity: true)
            queue.append(s)
            var head = 0
            var touchesBorder = false
            while head < queue.count {
                let c = queue[head]; head += 1
                let x = c % w, y = c / w
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touchesBorder = true }
                if x > 0, m[c - 1] == 0, !seen[c - 1] { seen[c - 1] = true; queue.append(c - 1) }
                if x + 1 < w, m[c + 1] == 0, !seen[c + 1] { seen[c + 1] = true; queue.append(c + 1) }
                if y > 0, m[c - w] == 0, !seen[c - w] { seen[c - w] = true; queue.append(c - w) }
                if y + 1 < h, m[c + w] == 0, !seen[c + w] { seen[c + w] = true; queue.append(c + w) }
            }
            if !touchesBorder, queue.count <= limit {
                for c in queue { m[c] = 255 }
            }
        }
    }

    /// 可分離方框模糊，用於邊緣羽化
    private static func boxBlur(_ src: [UInt8], _ w: Int, _ h: Int, _ r: Int) -> [UInt8] {
        var tmp = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let lo = max(0, x - r), hi = min(w - 1, x + r)
                var s = 0
                for xx in lo...hi { s += Int(src[y * w + xx]) }
                tmp[y * w + x] = Float(s) / Float(hi - lo + 1)
            }
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let lo = max(0, y - r), hi = min(h - 1, y + r)
            for x in 0..<w {
                var s: Float = 0
                for yy in lo...hi { s += tmp[yy * w + x] }
                out[y * w + x] = UInt8(max(0, min(255, s / Float(hi - lo + 1))))
            }
        }
        return out
    }
}

// MARK: - Core ML 顯著物件分割（U²-Netp）

/// 內建 U²-Netp（Apache-2.0）顯著物件分割模型，離線執行，模擬器與真機皆可。
///
/// - 模型：`U2Netp.mlpackage`，由 `Scripts/convert_u2netp_to_coreml.py` 轉出（約 2.5 MB，FP16）
/// - 輸入：`image`，320×320 RGB（BGRA 像素緩衝，整張圖拉伸成 320×320；模型內做 ÷255 與 ImageNet 正規化）
/// - 輸出：`mask`，1×1×320×320，0~1 的前景機率
/// - 後處理：min-max 正規化 → 雙線性放大回工作解析度 → 以 0.5 為界二值化（放大的平滑邊界即天然的邊緣羽化基礎，
///   之後仍由 CutoutRefiner 做開閉運算、填洞、內縮與羽化）
/// - 若模型檔未加入 target（找不到 U2Netp.mlmodelc），或預測失敗，會靜默回傳 nil，由流程退到下一種方法。
enum CoreMLSaliency {
    static let inputSize = 320
    private static let lock = NSLock()   // 同一時間只跑一個預測，限制記憶體與 CPU 峰值

    private static let model: MLModel? = {
        guard let url = Bundle.main.url(forResource: "U2Netp", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly
        #else
        config.computeUnits = .all
        #endif
        return try? MLModel(contentsOf: url, configuration: config)
    }()

    static var isAvailable: Bool { model != nil }

    /// 回傳 width×height 的前景遮罩（0~255），無法判斷時回傳 nil
    static func mask(for source: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard let model, width > 0, height > 0 else { return nil }
        let size = inputSize

        return autoreleasepool { () -> [UInt8]? in
            var pixelBuffer: CVPixelBuffer?
            let attrs: [CFString: Any] = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ]
            guard CVPixelBufferCreate(
                kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
                attrs as CFDictionary, &pixelBuffer
            ) == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

            CVPixelBufferLockBaseAddress(buffer, [])
            let drawn: Bool = {
                guard let base = CVPixelBufferGetBaseAddress(buffer),
                      let ctx = CGContext(
                          data: base, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                              | CGBitmapInfo.byteOrder32Little.rawValue
                      ) else { return false }
                ctx.interpolationQuality = .high
                ctx.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
                return true
            }()
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard drawn else { return nil }

            lock.lock()
            defer { lock.unlock() }
            guard let input = try? MLDictionaryFeatureProvider(
                      dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)]
                  ),
                  let output = try? model.prediction(from: input),
                  let array = output.featureValue(for: "mask")?.multiArrayValue,
                  array.shape.count >= 2 else { return nil }

            // 依 strides 讀取（FP16 輸出可能有對齊填充），並找出最小／最大值做正規化
            let strides = array.strides.map { $0.intValue }
            let rowStride = strides[strides.count - 2]
            let colStride = strides[strides.count - 1]
            var values = [Float](repeating: 0, count: size * size)
            var lo = Float.greatestFiniteMagnitude
            var hi = -Float.greatestFiniteMagnitude
            for y in 0..<size {
                for x in 0..<size {
                    let v = array[y * rowStride + x * colStride].floatValue
                    values[y * size + x] = v
                    lo = min(lo, v)
                    hi = max(hi, v)
                }
            }
            // 動態範圍太小代表模型沒找到明確主體
            guard hi - lo > 0.25 else { return nil }
            let range = hi - lo
            var small = [UInt8](repeating: 0, count: size * size)
            for i in 0..<(size * size) {
                small[i] = UInt8(max(0, min(255, (values[i] - lo) / range * 255)))
            }

            // 放大回工作解析度（雙線性）
            guard let provider = CGDataProvider(data: Data(small) as CFData),
                  let smallImage = CGImage(
                      width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8,
                      bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: true,
                      intent: .defaultIntent
                  ) else { return nil }
            var full = [UInt8](repeating: 0, count: width * height)
            guard let gctx = CGContext(
                data: &full, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return nil }
            gctx.interpolationQuality = .high
            gctx.draw(smallImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return full
        }
    }
}

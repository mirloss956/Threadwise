import CoreImage
import CoreImage.CIFilterBuiltins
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
    static func cachedCutout(for data: Data) -> UIImage? {
        cutoutMemoryCache.object(forKey: cacheKey(for: data) as NSString)
    }

    /// 使用 Vision 移除衣物照片背景並裁切多餘透明邊界，失敗時回傳 nil 由呼叫端降級顯示原圖
    static func cutoutImage(for data: Data) async -> UIImage? {
        let key = cacheKey(for: data)
        if let cached = cutoutMemoryCache.object(forKey: key as NSString) {
            return cached
        }
        let image = await GarmentCutoutCache.shared.cutout(for: data, key: key)
        if let image {
            cutoutMemoryCache.setObject(image, forKey: key as NSString)
        }
        return image
    }

    private static let cutoutMemoryCache = NSCache<NSString, UIImage>()

    private static func cacheKey(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return "v3_" + digest.map { String(format: "%02x", $0) }.joined()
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

    func cutout(for data: Data, key: String) async -> UIImage? {
        if let diskImage = loadFromDisk(key: key) {
            return diskImage
        }

        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let task = Task.detached(priority: .userInitiated) { [ciContext] () -> UIImage? in
            Self.generateCutout(from: data, ciContext: ciContext)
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

    private static func generateCutout(from data: Data, ciContext: CIContext) -> UIImage? {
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

        // 控制去背處理的最大邊長為 900px，兼顧衣櫃顯示清晰度與效能
        let maxWorkingDimension: CGFloat = 900
        let longest = max(normalizedCI.extent.width, normalizedCI.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxWorkingDimension / longest)
        let workingImage = scale < 1
            ? normalizedCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : normalizedCI

        let foregroundRequest = VNGenerateForegroundInstanceMaskRequest()
        let faceRequest = VNDetectFaceRectanglesRequest()
        let poseRequest = VNDetectHumanBodyPoseRequest()

        let handler = VNImageRequestHandler(ciImage: workingImage, options: [:])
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
                    let cleaned = removeNonClothingParts(
                        from: renderedCG,
                        faces: faces,
                        pose: pose
                    ) ?? renderedCG
                    return trimTransparentBounds(of: cleaned) ?? UIImage(cgImage: cleaned)
                }
            }
        }

        // Simulator 或不支援 Vision 主體遮罩時，改用邊緣連通背景移除並只保留最大衣物連通區塊
        guard let workingCG = ciContext.createCGImage(workingImage, from: workingImage.extent) else {
            return nil
        }
        return removeBorderBackgroundFallback(from: workingCG)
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

    /// 由圖片四邊向外圍色彩連通填充透明遮罩，並僅保留最大連通衣物區塊以捨棄旁物
    private static func removeBorderBackgroundFallback(from cgImage: CGImage) -> UIImage? {
        let width = cgImage.width
        let height = cgImage.height
        let totalPixels = width * height
        guard width > 16, height > 16 else { return nil }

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

        // 取四個角落小區塊的平均色作為參考背景色
        func sampleAverage(xs: Range<Int>, ys: Range<Int>) -> (r: Int, g: Int, b: Int) {
            var sr = 0, sg = 0, sb = 0, count = 0
            for y in ys {
                for x in xs {
                    let i = (y * width + x) * 4
                    sr += Int(pixels[i])
                    sg += Int(pixels[i + 1])
                    sb += Int(pixels[i + 2])
                    count += 1
                }
            }
            guard count > 0 else { return (255, 255, 255) }
            return (sr / count, sg / count, sb / count)
        }

        let patch = max(4, min(12, min(width, height) / 20))
        let corners = [
            sampleAverage(xs: 0..<patch, ys: 0..<patch),
            sampleAverage(xs: (width - patch)..<width, ys: 0..<patch),
            sampleAverage(xs: 0..<patch, ys: (height - patch)..<height),
            sampleAverage(xs: (width - patch)..<width, ys: (height - patch)..<height)
        ]

        func colorDistSq(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Int {
            let dr = a.r - b.r
            let dg = a.g - b.g
            let db = a.b - b.b
            return dr * dr + dg * dg + db * db
        }

        var bg = (
            r: corners.map(\.r).reduce(0, +) / corners.count,
            g: corners.map(\.g).reduce(0, +) / corners.count,
            b: corners.map(\.b).reduce(0, +) / corners.count
        )
        let matchingCorners = corners.filter { colorDistSq($0, bg) <= 55 * 55 }
        if matchingCorners.count >= 2 {
            bg = (
                r: matchingCorners.map(\.r).reduce(0, +) / matchingCorners.count,
                g: matchingCorners.map(\.g).reduce(0, +) / matchingCorners.count,
                b: matchingCorners.map(\.b).reduce(0, +) / matchingCorners.count
            )
        }

        var isBackground = [Bool](repeating: false, count: totalPixels)
        var queue = [Int]()
        queue.reserveCapacity(totalPixels / 4)

        let maxDistFromBgSq = 46 * 46
        let maxNeighborStepSq = 24 * 24

        @inline(__always)
        func pixelRGB(_ idx: Int) -> (r: Int, g: Int, b: Int) {
            let o = idx * 4
            return (Int(pixels[o]), Int(pixels[o + 1]), Int(pixels[o + 2]))
        }

        func trySeed(_ idx: Int) {
            guard !isBackground[idx] else { return }
            let rgb = pixelRGB(idx)
            if colorDistSq(rgb, bg) <= maxDistFromBgSq {
                isBackground[idx] = true
                queue.append(idx)
            }
        }

        for x in 0..<width {
            trySeed(x)
            trySeed((height - 1) * width + x)
        }
        for y in 0..<height {
            trySeed(y * width)
            trySeed(y * width + (width - 1))
        }

        var head = 0
        while head < queue.count {
            let curr = queue[head]
            head += 1
            let currRGB = pixelRGB(curr)
            let cx = curr % width
            let cy = curr / width

            let neighbors = [
                cx > 0 ? curr - 1 : -1,
                cx + 1 < width ? curr + 1 : -1,
                cy > 0 ? curr - width : -1,
                cy + 1 < height ? curr + width : -1
            ]

            for next in neighbors where next >= 0 && !isBackground[next] {
                let nextRGB = pixelRGB(next)
                if colorDistSq(nextRGB, bg) <= maxDistFromBgSq
                    && colorDistSq(nextRGB, currRGB) <= maxNeighborStepSq {
                    isBackground[next] = true
                    queue.append(next)
                }
            }
        }

        let removedCount = queue.count
        let remainingCount = totalPixels - removedCount
        // 至少移除 4% 背景，且保留主體大於 3%，才視為有效去背
        guard removedCount * 25 > totalPixels, remainingCount * 33 > totalPixels else {
            return nil
        }

        // 邊緣羽化 1px，並將背景設為透明
        for y in 0..<height {
            for x in 0..<width {
                let idx = y * width + x
                let o = idx * 4
                if isBackground[idx] {
                    pixels[o] = 0
                    pixels[o + 1] = 0
                    pixels[o + 2] = 0
                    pixels[o + 3] = 0
                } else {
                    let touchesBg = (x > 0 && isBackground[idx - 1])
                        || (x + 1 < width && isBackground[idx + 1])
                        || (y > 0 && isBackground[idx - width])
                        || (y + 1 < height && isBackground[idx + width])
                    if touchesBg {
                        pixels[o] = UInt8(Int(pixels[o]) * 3 / 4)
                        pixels[o + 1] = UInt8(Int(pixels[o + 1]) * 3 / 4)
                        pixels[o + 2] = UInt8(Int(pixels[o + 2]) * 3 / 4)
                        pixels[o + 3] = 190
                    }
                }
            }
        }

        // 捨棄獨立於主衣物之外的非衣物小物
        keepLargestForegroundComponent(in: &pixels, width: width, height: height)

        guard let maskedCG = context.makeImage() else { return nil }
        return trimTransparentBounds(of: maskedCG) ?? UIImage(cgImage: maskedCG)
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

        // 若主體面積過小（小於原圖 0.5%），視為誤判並降級顯示原圖
        guard minX <= maxX, minY <= maxY, opaqueCount * 200 > width * height else {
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

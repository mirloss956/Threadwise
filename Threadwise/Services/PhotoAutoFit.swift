import CoreGraphics
import Foundation
import UIKit
import Vision

/// OOTD 照片自動調整：用 Vision 在裝置端偵測人物，讓全身盡量完整展示。
/// 不會修改原始照片，只產生一張 9:16 的調整版供顯示。
enum PhotoAutoFit {
    enum Status: String {
        /// 人物佔比太小或偏離中央，已以人物為中心裁切並放大
        case cropped
        /// 人物完整但無法用 9:16 裁切框容納，改為完整顯示並以模糊背景填充
        case padded
        /// 人物貼到上下邊緣（疑似被切頭或切腳），改為完整顯示並提示重拍
        case incomplete
        /// 人物大小與位置合適，不需調整
        case unchanged
        /// 沒偵測到人物或偵測失敗，不改圖
        case none
    }

    struct Result {
        var status: Status
        /// 調整後的 JPEG；unchanged／none 時為 nil
        var data: Data?
        /// 人物框，正規化座標（原點在左上），相對於「調整後的圖」（沒有調整版時為原圖）。沒偵測到人物時為 nil
        var personRect: CGRect?
        /// 人物框相對於原圖
        var originalPersonRect: CGRect?
    }

    /// 演算法版本；變更後舊紀錄會重新處理
    static let version = 4

    /// 顯示用比例（寬 / 高），與詳細頁一致
    static let targetAspect: CGFloat = 9.0 / 16.0
    /// 目標：人物（頭到腳）高度約占顯示畫面高度的 3/5。
    /// 規則：目前占比 ≥ 0.55 不放大；低於就裁切，讓人物高度剛好約 0.6，
    /// 但裁切框一定要完整包含外擴後的安全框，且不超出原圖。
    static let targetPersonHeightRatio: CGFloat = 0.6
    static let noZoomPersonHeightRatio: CGFloat = 0.55
    /// 人物框距離上下邊緣小於此比例，視為貼邊（被切頭或切腳）
    static let edgeTolerance: CGFloat = 0.02
    /// 人物框外擴的安全邊距（相對人物框尺寸）。Vision 的框常比實際略小（頭髮、鞋子、手持物），
    /// 所以上下都多留一些，裁切範圍一定要完整包含這個外擴後的框。
    static let padTop: CGFloat = 0.15
    static let padBottom: CGFloat = 0.12
    static let padSide: CGFloat = 0.15

    /// 偵測並調整。CPU 密集，請在背景執行緒呼叫（ViewModel 以 Task.detached 呼叫）。
    static func process(_ data: Data) -> Result {
        guard let image = UIImage(data: data), let cgImage = normalizedCGImage(image) else {
            return Result(status: .none, data: nil)
        }
        guard let box = detectPerson(in: cgImage) else { return Result(status: .none, data: nil) }
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        let original = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        // Vision 座標原點在左下，轉成左上、像素單位
        let person = CGRect(
            x: box.minX * width,
            y: (1 - box.maxY) * height,
            width: box.width * width,
            height: box.height * height
        )

        // 外擴後的安全框（像素）。裁切與顯示都以它為準
        let imageRect = CGRect(x: 0, y: 0, width: width, height: height)
        let safe = CGRect(
            x: person.minX - person.width * padSide,
            y: person.minY - person.height * padTop,
            width: person.width * (1 + padSide * 2),
            height: person.height * (1 + padTop + padBottom)
        ).intersection(imageRect)
        let safeNormalized = CGRect(x: safe.minX / width, y: safe.minY / height, width: safe.width / width, height: safe.height / height)

        let touchesTopOrBottom = box.minY < edgeTolerance || box.maxY > 1 - edgeTolerance
        if touchesTopOrBottom {
            return render(.incomplete, pad: cgImage, person: original)
        }

        guard let window = cropWindow(person: person, safe: safe, imageSize: CGSize(width: width, height: height)) else {
            return render(.padded, pad: cgImage, person: safeNormalized)
        }
        // 預設顯示會以 9:16 置中填滿；若人物夠大且已完整落在該範圍內就不調整
        let defaultWindow = centeredWindow(imageSize: CGSize(width: width, height: height))
        let bigEnough = person.height / defaultWindow.height >= noZoomPersonHeightRatio
        if bigEnough && defaultWindow.insetBy(dx: -1, dy: -1).contains(safe) {
            return Result(status: .unchanged, data: nil, personRect: safeNormalized, originalPersonRect: safeNormalized)
        }
        guard let cropped = cgImage.cropping(to: window.integral) else { return Result(status: .none, data: nil) }
        let inCrop = CGRect(
            x: (safe.minX - window.integral.minX) / window.integral.width,
            y: (safe.minY - window.integral.minY) / window.integral.height,
            width: safe.width / window.integral.width,
            height: safe.height / window.integral.height
        )
        // 驗證：裁切結果必須完整包含安全框，否則寧可不裁，改為完整顯示
        guard window.integral.insetBy(dx: -1, dy: -1).contains(safe) else {
            return render(.padded, pad: cgImage, person: safeNormalized)
        }
        return Result(status: .cropped, data: jpeg(from: UIImage(cgImage: cropped)), personRect: inCrop, originalPersonRect: safeNormalized)
    }

    // MARK: - Vision

    /// 回傳最大的人物框（Vision 正規化座標，原點在左下）。偵測失敗或框太小時為 nil。
    private static func detectPerson(in cgImage: CGImage) -> CGRect? {
        let request = VNDetectHumanRectanglesRequest()
        // 預設只偵測上半身；要判斷腳有沒有被切到，需要全身框
        request.upperBodyOnly = false
        let poseRequest = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        // 姿勢偵測只是補強，失敗（例如部分模擬器不支援）時仍用人物框
        try? handler.perform([poseRequest])
        let best = (request.results ?? [])
            .filter { $0.confidence >= 0.5 }
            .max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
        guard var rect = best?.boundingBox, rect.width * rect.height >= 0.02 else { return nil }
        // 與身體姿勢關節點（頭、肩、手、腳）取聯集，補足人物框漏掉的頭部或鞋子
        for pose in poseRequest.results ?? [] {
            guard let points = try? pose.recognizedPoints(.all) else { continue }
            let joints = points.values.filter { $0.confidence >= 0.3 }.map(\.location)
            guard let first = joints.first else { continue }
            var jointBox = CGRect(x: first.x, y: first.y, width: 0, height: 0)
            for point in joints { jointBox = jointBox.union(CGRect(x: point.x, y: point.y, width: 0, height: 0)) }
            // 只併入與人物框明顯重疊的姿勢，避免把背景中的其他人算進來
            if jointBox.intersection(rect).width * jointBox.intersection(rect).height > 0 { rect = rect.union(jointBox) }
        }
        return rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    // MARK: - 幾何

    /// 9:16 置中填滿時實際看到的範圍（像素）
    private static func centeredWindow(imageSize: CGSize) -> CGRect {
        let fit = fittedSize(maxSize: imageSize)
        return CGRect(
            x: (imageSize.width - fit.width) / 2,
            y: (imageSize.height - fit.height) / 2,
            width: fit.width,
            height: fit.height
        )
    }

    /// 影像內可放得下的最大 9:16 範圍
    private static func fittedSize(maxSize: CGSize) -> CGSize {
        var w = maxSize.width
        var h = w / targetAspect
        if h > maxSize.height {
            h = maxSize.height
            w = h * targetAspect
        }
        return CGSize(width: w, height: h)
    }

    /// 以人物為中心、含邊距的 9:16 裁切框；容納不下時回傳 nil
    private static func cropWindow(person: CGRect, safe: CGRect, imageSize: CGSize) -> CGRect? {
        let limit = fittedSize(maxSize: imageSize)
        // 必須包含安全框，才不會切到頭腳；放不下就不裁（呼叫端改為完整顯示）
        let minimum = max(safe.height, safe.width / targetAspect)
        guard minimum <= limit.height + 0.5 else { return nil }
        // 讓人物高度約占視窗 3/5；不放大過度（不小於 minimum），也不超出原圖
        let h = min(max(person.height / targetPersonHeightRatio, minimum), limit.height)
        let w = h * targetAspect
        var x = safe.midX - w / 2
        var y = safe.midY - h / 2
        x = min(max(0, x), imageSize.width - w)
        y = min(max(0, y), imageSize.height - h)
        let window = CGRect(x: x, y: y, width: w, height: h)
        return window.contains(safe.insetBy(dx: 1, dy: 1)) ? window : nil
    }

    // MARK: - 輸出

    /// 完整顯示：把整張照片以 aspect fit 放進 9:16 畫布，背景用同一張照片放大模糊填充
    private static func render(_ status: Status, pad cgImage: CGImage, person: CGRect, inset: CGFloat = 1) -> Result {
        let canvasHeight = Constants.maxImageDimension
        let canvas = CGSize(width: (canvasHeight * targetAspect).rounded(), height: canvasHeight)
        let image = UIImage(cgImage: cgImage)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            // 背景：先縮成很小的圖再放大，等同模糊
            let tiny = CGSize(width: 18, height: 32)
            let small = UIGraphicsImageRenderer(size: tiny, format: format).image { _ in
                image.draw(in: Self.rect(of: image.size, filling: tiny))
            }
            context.cgContext.interpolationQuality = .high
            small.draw(in: CGRect(origin: .zero, size: canvas))
            UIColor.white.withAlphaComponent(0.25).setFill()
            context.fill(CGRect(origin: .zero, size: canvas))
            // 前景：完整照片
            image.draw(in: Self.rect(of: image.size, fitting: canvas, inset: inset))
        }
        // 人物框換算到畫布內（前景照片所在的位置）
        let fit = rect(of: image.size, fitting: canvas, inset: inset)
        let inCanvas = CGRect(
            x: (fit.minX + person.minX * fit.width) / canvas.width,
            y: (fit.minY + person.minY * fit.height) / canvas.height,
            width: person.width * fit.width / canvas.width,
            height: person.height * fit.height / canvas.height
        )
        return Result(status: status, data: jpeg(from: rendered), personRect: inCanvas, originalPersonRect: person)
    }

    private static func rect(of size: CGSize, fitting canvas: CGSize, inset: CGFloat = 1) -> CGRect {
        let scale = min(canvas.width / size.width, canvas.height / size.height) * inset
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }

    private static func rect(of size: CGSize, filling canvas: CGSize) -> CGRect {
        let scale = max(canvas.width / size.width, canvas.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }

    /// 長邊限制在 maxImageDimension 內並轉 JPEG
    private static func jpeg(from image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > Constants.maxImageDimension else { return image.jpegData(compressionQuality: 0.8) }
        let ratio = Constants.maxImageDimension / longest
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.8)
    }

    /// 把方向資訊畫進像素，讓 Vision 座標與裁切一致
    private static func normalizedCGImage(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
        }.cgImage
    }
}

import Foundation
import ImageIO
import Vision

/// 图片里的字：本机认出来，只为了搜得到（截图、微信里的图，库里 15% 的记录是图，原来只能靠眼睛翻）。
///
/// 认字在单独的子进程里做（`clip index-images`，后台优先级，认完就退）：Vision 的模型不留在常驻的 Clip 里。
/// 结果存 `image_text` 表，按图片内容的 hash 记；图片删了跟着删。不联网、不进 iCloud 归档。
enum ImageText {
    static let maxPixels = 4096

    /// 认不出字 = 空串；图读不了 = nil；Vision 自己出错才抛（那时别把空结果记下来）。
    static func recognize(_ url: URL) throws -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { return nil }
        guard image.width > 2, image.height > 2 else { return "" }   // Vision 拒收 2 像素以内的图
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// 还没认过的图，新的在前。每认完一张就存，中途停下不白做。
    static func index(_ store: ClipStore, limit: Int = .max) throws -> (done: Int, withText: Int, left: Int) {
        var done = 0, withText = 0
        while done < limit, let next = try store.nextUnreadImage() {
            let text = try autoreleasepool { try recognize(store.blobDir.appendingPathComponent(next.blob)) } ?? ""
            try store.setImageText(hash: next.hash, text)
            done += 1
            if !text.isEmpty { withText += 1 }
        }
        return (done, withText, try store.unreadImageCount())
    }
}

#if !APP_STORE
/// 运行中的 Clip：有没认过的图就起一次子进程，同时只有一个。
@MainActor
final class ImageTextIndexer {
    private let store: ClipStore
    private let finished: () -> Void
    private var child: Process?
    private var scheduled = false

    init(store: ClipStore, finished: @escaping () -> Void) { self.store = store; self.finished = finished }

    /// 复制是一阵一阵的：等几秒，一次认完。
    func wake(after seconds: Double = 3) {
        guard !scheduled, child == nil else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { self?.scheduled = false; self?.start() }
        }
    }

    private func start() {
        guard child == nil, let executable = Bundle.main.executableURL, ((try? store.unreadImageCount()) ?? 0) > 0 else { return }
        let process = Process()
        process.executableURL = executable
        // 一次 25 张：同一个进程连着认 100 张，占用从 145 MB 涨到 470 MB；分批退出就一直是低的。
        process.arguments = ["index-images", "--limit", "25", "--json"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .background
        process.terminationHandler = { [weak self] ended in
            let ok = ended.terminationStatus == 0
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.child = nil
                    self.finished()
                    // 认的时候又复制了新图。出错的不连着重试，等下一次复制或下次启动。
                    if ok, ((try? self.store.unreadImageCount()) ?? 0) > 0 { self.wake() }
                }
            }
        }
        do { try process.run(); child = process } catch { child = nil }
    }
}
#endif

import Foundation
import ImageIO
import UniformTypeIdentifiers
import UserNotifications

/// Intercepts killed/background APNs push payloads containing FCM `fcm_options.image`
/// or `image_url`, downloads the image within Apple's execution budget, and attaches it
/// as a `UNNotificationAttachment` so iOS displays WhatsApp-style rich lock-screen previews.
final class NotificationService: UNNotificationServiceExtension {
    private let stateLock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?
    private var activeTask: URLSessionDownloadTask?
    private var hasDelivered = false

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        stateLock.lock()
        self.contentHandler = contentHandler
        self.bestAttemptContent = (request.content.mutableCopy() as? UNMutableNotificationContent)
        self.hasDelivered = false
        stateLock.unlock()

        guard let bestAttemptContent = self.bestAttemptContent else {
            contentHandler(request.content)
            return
        }

        guard let imageUrl = Self.extractImageURL(from: request.content.userInfo) else {
            deliver(bestAttemptContent)
            return
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData

        let session = URLSession(configuration: config)
        let task = session.downloadTask(with: imageUrl) { [weak self] tempUrl, response, error in
            guard let self = self else { return }
            defer { session.finishTasksAndInvalidate() }

            guard error == nil, let tempUrl = tempUrl else {
                self.deliver(bestAttemptContent)
                return
            }

            if let httpResponse = response as? HTTPURLResponse,
               !(200...299).contains(httpResponse.statusCode) {
                self.deliver(bestAttemptContent)
                return
            }

            if let attachment = Self.createAttachment(
                fromDownloadedFile: tempUrl,
                response: response,
                sourceUrl: imageUrl
            ) {
                bestAttemptContent.attachments = [attachment]
            }

            self.deliver(bestAttemptContent)
        }

        stateLock.lock()
        if hasDelivered {
            stateLock.unlock()
            session.invalidateAndCancel()
            return
        }
        activeTask = task
        stateLock.unlock()

        task.resume()
    }

    override func serviceExtensionTimeWillExpire() {
        stateLock.lock()
        let task = activeTask
        activeTask = nil
        let content = bestAttemptContent
        stateLock.unlock()

        task?.cancel()
        if let content = content {
            deliver(content)
        }
    }

    private func deliver(_ content: UNNotificationContent) {
        stateLock.lock()
        if hasDelivered {
            stateLock.unlock()
            return
        }
        hasDelivered = true
        let handler = contentHandler
        contentHandler = nil
        activeTask = nil
        stateLock.unlock()

        handler?(content)
    }

    private static func extractImageURL(from userInfo: [AnyHashable: Any]) -> URL? {
        var candidates: [String] = []

        if let fcmOptions = userInfo["fcm_options"] as? [AnyHashable: Any],
           let urlString = fcmOptions["image"] as? String {
            candidates.append(urlString)
        }
        if let direct = userInfo["image_url"] as? String {
            candidates.append(direct)
        }
        if let camel = userInfo["imageUrl"] as? String {
            candidates.append(camel)
        }
        if let gcmImage = userInfo["gcm.notification.image"] as? String {
            candidates.append(gcmImage)
        }
        if let nestedData = userInfo["data"] as? [AnyHashable: Any],
           let nestedUrl = nestedData["image_url"] as? String {
            candidates.append(nestedUrl)
        }

        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                continue
            }
            return url
        }
        return nil
    }

    private static func createAttachment(
        fromDownloadedFile downloadedUrl: URL,
        response: URLResponse?,
        sourceUrl: URL
    ) -> UNNotificationAttachment? {
        let resolvedExt = resolveExtension(response: response, sourceUrl: sourceUrl)
        let tempDir = FileManager.default.temporaryDirectory
        let baseName = UUID().uuidString

        // iOS UNNotificationAttachment directly accepts jpg/jpeg/png/gif.
        let directlySupported = ["jpg", "jpeg", "png", "gif"]
        if directlySupported.contains(resolvedExt) {
            let destUrl = tempDir.appendingPathComponent("\(baseName).\(resolvedExt)")
            do {
                try FileManager.default.moveItem(at: downloadedUrl, to: destUrl)
                return try UNNotificationAttachment(identifier: baseName, url: destUrl, options: nil)
            } catch {
                try? FileManager.default.removeItem(at: destUrl)
                return nil
            }
        }

        // Normalize HEIC/WEBP/unknown payloads into JPEG via ImageIO so attachment creation succeeds.
        let jpegDestUrl = tempDir.appendingPathComponent("\(baseName).jpg")
        if transcodeToJPEG(from: downloadedUrl, to: jpegDestUrl) {
            do {
                return try UNNotificationAttachment(identifier: baseName, url: jpegDestUrl, options: nil)
            } catch {
                try? FileManager.default.removeItem(at: jpegDestUrl)
                return nil
            }
        }
        try? FileManager.default.removeItem(at: jpegDestUrl)

        // Fallback attempt as JPEG copy if ImageIO transcode didn't apply.
        let fallbackUrl = tempDir.appendingPathComponent("\(baseName).jpg")
        do {
            try FileManager.default.moveItem(at: downloadedUrl, to: fallbackUrl)
            return try UNNotificationAttachment(identifier: baseName, url: fallbackUrl, options: nil)
        } catch {
            try? FileManager.default.removeItem(at: fallbackUrl)
            return nil
        }
    }

    private static func resolveExtension(response: URLResponse?, sourceUrl: URL) -> String {
        if let mime = response?.mimeType?.lowercased() {
            if mime.contains("png") { return "png" }
            if mime.contains("jpeg") || mime.contains("jpg") { return "jpg" }
            if mime.contains("gif") { return "gif" }
            if mime.contains("webp") { return "webp" }
            if mime.contains("heic") || mime.contains("heif") { return "heic" }
        }
        let pathExt = sourceUrl.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"].contains(pathExt) {
            return pathExt
        }
        return "jpg"
    }

    private static func transcodeToJPEG(from sourceUrl: URL, to destinationUrl: URL) -> Bool {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
        ]
        guard let imageSource = CGImageSourceCreateWithURL(sourceUrl as CFURL, sourceOptions as CFDictionary),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(
                  destinationUrl as CFURL,
                  UTType.jpeg.identifier as CFString,
                  1,
                  nil
              ) else {
            return false
        }
        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.88,
        ]
        CGImageDestinationAddImage(destination, cgImage, destOptions as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}

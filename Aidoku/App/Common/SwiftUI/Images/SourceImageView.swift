//
//  SourceImageView.swift
//  Aidoku
//
//  Created by Skitty on 4/26/25.
//

import AidokuRunner
import Nuke
import NukeUI
import SwiftUI
import ImageIO
import UIKit

struct SourceImageView: View {
    var source: AidokuRunner.Source?

    let imageUrl: String
    var width: CGFloat?
    var height: CGFloat?
    var downsampleWidth: CGFloat?
    var contentMode: ContentMode = .fill
    var placeholder = "MangaPlaceholder"
    var animation: Animation? = .default

    @State private var imageRequest: ImageRequest?

    private var processors: [ImageProcessing] {
        var processors: [ImageProcessing] = []
        if let downsampleWidth {
            processors.append(DownsampleProcessor(width: downsampleWidth))
        }
        if let source, source.features.processesCovers {
            processors.append(CoverInterceptorProcessor(source: source))
        }
        return processors
    }

    @State private var localCover: UIImage?

    var body: some View {
        if let url = URL(string: imageUrl), let file = LocalCoverLoader.localFile(url) {
            Group {
                if let localCover {
                    Image(uiImage: localCover)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: width, height: height)
                } else {
                    remoteOrFallback
                }
            }
            .task(id: imageUrl) {
                localCover = nil
                let image = await LocalCoverLoader.shared.thumbnail(file, pixels: downsampleWidth == nil ? 2048 : 768)
                guard !Task.isCancelled else { return }
                localCover = image
                if image == nil { await loadImageRequest(url: imageUrl) }
            }
        } else {
            remoteOrFallback
        }
    }

    private var remoteOrFallback: some View {
        LazyImage(
            request: imageRequest,
            transaction: .init(animation: animation)
        ) { state in
            if state.imageContainer?.type == .gif, let data = state.imageContainer?.data {
                GIFImage(
                    image: state.imageContainer?.image,
                    data: data,
                    contentMode: contentMode
                )
                    .frame(width: width, height: height)
                    .id(state.image != nil ? imageUrl : "placeholder") // ensures only opacity is animated
            } else {
                let result = if let image = state.image {
                    image
                } else {
                    Image(placeholder)
                }
                result
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(width: width, height: height)
                    .id(state.image != nil ? imageUrl : "placeholder") // ensures only opacity is animated
            }
        }
        .processors(processors)
        .onAppear {
            guard imageRequest == nil, !isDirectCover else { return }
            Task {
                await loadImageRequest(url: imageUrl)
            }
        }
        .onChange(of: imageUrl) { newValue in
            imageRequest = nil
            guard !isDirectCover else { return }
            Task {
                await loadImageRequest(url: newValue)
            }
        }
    }

    private var isDirectCover: Bool {
        guard let url = URL(string: imageUrl) else { return false }
        return LocalCoverLoader.localFile(url) != nil
    }

    func loadImageRequest(url: String) async {
        let url = URL(string: url)
        if let fileUrl = url?.toAidokuFileUrl() {
            imageRequest = ImageRequest(url: fileUrl)
            return
        }
        guard let source, let url, !url.isFileURL else {
            imageRequest = ImageRequest(url: url)
            return
        }
        imageRequest = ImageRequest(
            urlRequest: await source.getModifiedImageRequest(url: url, context: nil),
            userInfo: [.processesKey: source.features.processesCovers]
        )
    }
}

// Serialize disk decoding to bound peak memory while scrolling a large library.
actor LocalCoverLoader {
    static let shared = LocalCoverLoader()
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    static func localFile(_ url: URL) -> URL? {
        guard url.scheme == "aidoku-image", url.pathExtension.lowercased() != "gif" else { return nil }
        // Resolve against the currently selected Local root (which may be a security-scoped
        // folder chosen by the user), not always Documents/Local.
        return OfflinePaths.cover(url, root: OfflinePaths.currentRoot)
    }

    func thumbnail(_ file: URL, pixels: Int) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let info = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let stamp = info?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(file.absoluteString)|\(pixels)|\(stamp)|\(info?.fileSize ?? 0)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let cgImage = LocalCover.thumbnail(file, pixels: pixels) else {
            LogManager.logger.error("LocalCover: thumbnail failed, readable=\(FileManager.default.isReadableFile(atPath: file.path))")
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        cache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }
}

import SwiftUI
import ImageIO

struct ScreenshotStrip: View {
    let images: [String]
    let height: CGFloat
    private struct Selection: Identifiable { let id: Int }
    @State private var selection: Selection?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(images.indices, id: \.self) { index in
                    ScreenshotImage(link: images[index], pixels: Int(height * UIScreen.main.scale)) { image in
                        Button { selection = Selection(id: index) } label: {
                            Image(uiImage: image).resizable().scaledToFit().frame(height: height)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Screenshots") + " \(index + 1)")
                        .accessibilityIdentifier("screenshot.\(Int(height)).\(index)")
                    }
                    .id(images[index])
                    .frame(minWidth: 64, minHeight: height, maxHeight: height)
                    .background(Theme.surfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
            }
        }.frame(height: height)
        .fullScreenCover(item: $selection) { selected in
            ScreenshotViewer(images: images, index: selected.id)
        }
    }
}

private struct ScreenshotImage<Content: View>: View {
    let link: String
    let pixels: Int
    let content: (UIImage) -> Content
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image { content(image) }
            else if failed {
                Button { attempt += 1 } label: { Label(L("Retry"), systemImage: "arrow.clockwise") }
                    .font(SayoType.caption).foregroundColor(Theme.lilac)
            } else { ProgressView().tint(Theme.lilac) }
        }
        .task(id: attempt) {
            guard image == nil else { return }
            failed = false
            do {
                let result = try await Self.load(link, pixels: pixels)
                try Task.checkCancellation()
                image = result
            } catch { failed = !Task.isCancelled }
        }
    }

    private static func load(_ link: String, pixels: Int) async throws -> UIImage {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        try Task.checkCancellation()
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw URLError(.cannotDecodeContentData)
        }
        return UIImage(cgImage: cg)
    }
}

private struct ScreenshotViewer: View {
    let images: [String]
    @State var index: Int
    @State private var controls = true
    @State private var zoomed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(images.indices, id: \.self) { i in
                    Group {
                        if abs(index - i) <= 1 {
                            ScreenshotImage(link: images[i], pixels: 4096) { image in
                                ZoomImage(image: image, active: i == index, tap: { controls.toggle() },
                                          zoom: { if i == index { zoomed = $0 } })
                            }
                        } else { Color.clear }
                    }.tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .onChange(of: index) { _ in zoomed = false }
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
                if !zoomed && value.translation.height > 100 && value.translation.height > abs(value.translation.width) * 1.5 {
                    dismiss()
                }
            })
            if controls {
                HStack {
                    Text("\(index + 1) / \(images.count)").monospacedDigit()
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).frame(width: 44, height: 44)
                    }.accessibilityLabel(L("Close")).accessibilityIdentifier("gallery.close")
                }
                .foregroundColor(.white).padding(.horizontal, 18)
                .background(Color.black.opacity(0.45))
            }
        }
        .preferredColorScheme(.dark)
        .edgeSwipeDismiss(enabled: !zoomed) { dismiss() }
    }
}

private struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    let active: Bool
    let tap: () -> Void
    let zoom: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.maximumZoomScale = 5
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = context.coordinator
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)
        ])
        let one = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.single))
        let two = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        two.numberOfTapsRequired = 2
        one.require(toFail: two)
        scroll.addGestureRecognizer(one)
        scroll.addGestureRecognizer(two)
        context.coordinator.picture = view
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.parent = self
        if !active && scroll.zoomScale != 1 { scroll.setZoomScale(1, animated: false) }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomImage
        weak var picture: UIImageView?
        init(_ parent: ZoomImage) { self.parent = parent }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { parent.zoom(scrollView.zoomScale > 1.01) }
        @objc func single() { parent.tap() }
        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 { scroll.setZoomScale(1, animated: true); return }
            let point = gesture.location(in: picture)
            let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
            scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                   width: size.width, height: size.height), animated: true)
        }
    }
}

import Combine
import SwiftUI
import UIKit

struct ReaderConfig: Equatable {
    var mode: ReaderMode
    var gap: CGFloat
    var crop: Bool
    var background: UIColor
    var preload: Int
    var taps: TapLayout
}

/// Shows the pages. UIKit is used here because it keeps very long strips smooth and in place.
struct ReaderPages: UIViewControllerRepresentable {
    @ObservedObject var model: ReaderModel
    var config: ReaderConfig
    var onMenu: () -> Void

    func makeUIViewController(context: Context) -> ReaderController { ReaderController(model: model, config: config, onMenu: onMenu) }
    func updateUIViewController(_ controller: ReaderController, context: Context) {
        controller.onMenu = onMenu
        controller.update(config: config)
    }
}

final class ReaderController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching {
    private let model: ReaderModel
    private var config: ReaderConfig
    var onMenu: () -> Void

    private let zoomView = UIScrollView()
    private let layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var items: [ReaderItem] = []
    private var generation = -1
    private var current = 0
    /// Height divided by width, learned as pictures load.
    private var ratios: [String: CGFloat] = [:]
    private var prefetching: [String: Task<Void, Never>] = [:]
    private var watchers = Set<AnyCancellable>()
    private var lastSize = CGSize.zero
    private var positioning = false
    /// The place to continue from. Kept until you scroll, because pages change height while their pictures load.
    private var resume: (item: Int, fraction: CGFloat)?

    init(model: ReaderModel, config: ReaderConfig, onMenu: @escaping () -> Void) {
        self.model = model
        self.config = config
        self.onMenu = onMenu
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        zoomView.delegate = self
        zoomView.minimumZoomScale = 1
        zoomView.showsVerticalScrollIndicator = false
        zoomView.showsHorizontalScrollIndicator = false
        zoomView.contentInsetAdjustmentBehavior = .never
        zoomView.bouncesZoom = true
        view.addSubview(zoomView)

        collection.dataSource = self
        collection.delegate = self
        collection.prefetchDataSource = self
        collection.contentInsetAdjustmentBehavior = .never
        collection.showsVerticalScrollIndicator = false
        collection.showsHorizontalScrollIndicator = false
        collection.scrollsToTop = false
        collection.accessibilityIdentifier = "readerPages"
        collection.register(PageCell.self, forCellWithReuseIdentifier: "page")
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "transition")
        zoomView.addSubview(collection)

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(single)

        applyConfig()
        model.$items.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.sync() }.store(in: &watchers)
        model.commands.sink { [weak self] in self?.perform($0) }.store(in: &watchers)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != lastSize, view.bounds.width > 0 else { return }
        lastSize = view.bounds.size
        let keep = current
        zoomView.zoomScale = 1
        // Not `frame`, which is unreliable on a mirrored view.
        zoomView.bounds = CGRect(origin: .zero, size: view.bounds.size)
        zoomView.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        zoomView.contentSize = view.bounds.size
        collection.frame = CGRect(origin: .zero, size: view.bounds.size)
        layout.invalidateLayout()
        collection.reloadData()
        collection.layoutIfNeeded()
        show(keep, animated: false)
        applyResume()
    }

    func update(config new: ReaderConfig) {
        guard new != config else { return }
        let old = config
        config = new
        guard isViewLoaded else { return }
        if old.crop != new.crop { ratios = [:] }
        applyConfig()
        let keep = current
        collection.reloadData()
        collection.layoutIfNeeded()
        show(keep, animated: false)
    }

    private func applyConfig() {
        zoomView.zoomScale = 1
        // Paged modes zoom each page. Scrolling modes zoom the whole strip.
        zoomView.maximumZoomScale = config.mode.isPaged ? 1 : 3
        layout.scrollDirection = config.mode.isPaged ? .horizontal : .vertical
        layout.minimumLineSpacing = config.mode == .vertical ? config.gap : 0
        layout.minimumInteritemSpacing = 0
        layout.invalidateLayout()
        collection.isPagingEnabled = config.mode.isPaged
        // Mirroring gives right-to-left order, and each cell is mirrored back. This must be on zoomView,
        // because zooming resets the transform of the view inside it.
        zoomView.transform = config.mode == .rightToLeft ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        view.backgroundColor = config.background
        collection.backgroundColor = config.background
    }

    // MARK: Data

    private func sync() {
        let new = model.items
        if model.generation == generation, new.count > items.count, !items.isEmpty {
            let added = (items.count..<new.count).map { IndexPath(item: $0, section: 0) }
            UIView.performWithoutAnimation {
                collection.performBatchUpdates {
                    items = new
                    collection.insertItems(at: added)
                }
            }
        } else if model.generation != generation || new != items {
            generation = model.generation
            items = new
            prefetching.values.forEach { $0.cancel() }
            prefetching = [:]
            zoomView.zoomScale = 1
            collection.reloadData()
            collection.layoutIfNeeded()
            if !items.isEmpty {
                resume = !config.mode.isPaged && model.startFraction > 0 ? (item: model.startItem, fraction: CGFloat(model.startFraction)) : nil
                show(model.startItem, animated: false)
                applyResume()
                preload(around: model.startItem)
            }
        }
    }

    private func request(_ page: ReaderPage) -> ImageRequest {
        var r = page.request
        let scale = max(view.window?.screen.scale ?? 3, 1)
        // A little extra detail on paged screens, where people zoom in to read.
        r.width = Int(max(view.bounds.width, 300) * scale * (config.mode.isPaged ? 1.5 : 1))
        r.crop = config.crop
        return r
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let mirror = config.mode == .rightToLeft ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        switch items[indexPath.item] {
        case .page(let page):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "page", for: indexPath) as! PageCell
            cell.contentView.transform = mirror
            cell.show(request(page), number: page.index + 1, zoomable: config.mode.isPaged, dark: config.background != .white) { [weak self] image in
                self?.learned(page.id, image)
            }
            return cell
        case .transition(let finished, let next):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "transition", for: indexPath)
            cell.contentView.transform = mirror
            let done = model.name(finished) ?? "", up = model.name(next)
            let ink: Color = config.background == .white ? .black : (config.background == .systemBackground ? .primary : .white)
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(spacing: 8) {
                    Text("Finished").font(.caption).opacity(0.6)
                    Text(done).font(.headline)
                    if let up {
                        Text("Next").font(.caption).opacity(0.6).padding(.top, 12)
                        Text(up).font(.headline)
                    } else {
                        Text("You're all caught up!").font(.subheadline).opacity(0.8).padding(.top, 12)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let size = view.bounds.size
        guard size.width > 0, items.indices.contains(indexPath.item) else { return CGSize(width: 1, height: 1) }
        if config.mode.isPaged { return size }
        switch items[indexPath.item] {
        case .page(let page): return CGSize(width: size.width, height: (size.width * (ratios[page.id] ?? 1.45)).rounded())
        case .transition: return CGSize(width: size.width, height: 260)
        }
    }

    /// Fixes the height of a page once its picture is known, without moving what you are looking at.
    private func learned(_ id: String, _ image: UIImage) {
        let ratio = image.size.height / max(image.size.width, 1)
        guard ratios[id] != ratio else { return }
        ratios[id] = ratio
        guard !config.mode.isPaged, let index = items.firstIndex(where: { if case .page(let p) = $0 { p.id == id } else { false } }),
              let old = layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return }
        let change = (view.bounds.width * ratio).rounded() - old.height
        guard abs(change) > 0.5 else { return }
        let top = collection.contentOffset.y
        UIView.performWithoutAnimation {
            layout.invalidateLayout()
            collection.layoutIfNeeded()
            if old.maxY <= top + 1 { collection.contentOffset.y = top + change }
            applyResume()
        }
    }

    // MARK: Preloading

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        indexPaths.forEach { prefetch($0.item) }
    }

    private func preload(around index: Int) {
        for i in (index + 1)..<(index + 1 + max(config.preload, 1)) { prefetch(i) }
        prefetch(index - 1)
    }

    private func prefetch(_ index: Int) {
        guard items.indices.contains(index), case .page(let page) = items[index], prefetching[page.id] == nil else { return }
        let request = request(page)
        guard ImagePipeline.shared.cached(request) == nil else { return }
        prefetching[page.id] = Task { [weak self] in
            let image = try? await ImagePipeline.shared.image(request)
            guard let self, !Task.isCancelled else { return }
            self.prefetching[page.id] = nil
            if let image { self.learned(page.id, image) }
        }
    }

    // MARK: Moving around

    private func show(_ index: Int, animated: Bool) {
        guard items.indices.contains(index), collection.numberOfItems(inSection: 0) > index else { return }
        positioning = true
        collection.scrollToItem(at: IndexPath(item: index, section: 0), at: config.mode.isPaged ? .centeredHorizontally : .top, animated: animated)
        positioning = false
        if !animated {
            current = index
            model.reached(index, paged: config.mode.isPaged)
        }
    }

    /// Puts the saved spot back in the middle of the screen.
    private func applyResume() {
        guard let resume, items.indices.contains(resume.item), lastSize.height > 0,
              let frame = layout.layoutAttributesForItem(at: IndexPath(item: resume.item, section: 0))?.frame else { return }
        let limit = max(collection.contentSize.height - collection.bounds.height, 0)
        positioning = true
        collection.contentOffset.y = min(max(frame.minY + frame.height * resume.fraction - collection.bounds.height / 2, 0), limit)
        positioning = false
        model.pageFraction = resume.fraction
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { resume = nil }

    /// Remembers the exact spot within a long page.
    private func rememberSpot() {
        guard !config.mode.isPaged, collection.contentOffset.y >= 20,
              let frame = layout.layoutAttributesForItem(at: IndexPath(item: current, section: 0))?.frame, frame.height > 0 else { model.pageFraction = 0; return }
        model.pageFraction = min(max((collection.bounds.midY - frame.minY) / frame.height, 0), 1)
    }

    private func perform(_ command: ReaderCommand) {
        resume = nil
        switch command {
        case .jump(let index):
            show(index, animated: false)
            preload(around: index)
        case .turn(let step):
            if config.mode.isPaged {
                show(min(max(current + step, 0), items.count - 1), animated: true)
            } else {
                let limit = max(collection.contentSize.height - collection.bounds.height, 0)
                let y = min(max(collection.contentOffset.y + CGFloat(step) * collection.bounds.height * 0.8, 0), limit)
                collection.setContentOffset(CGPoint(x: 0, y: y), animated: true)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collection, !positioning, !items.isEmpty else { return }
        let bounds = collection.bounds
        if let index = collection.indexPathForItem(at: CGPoint(x: bounds.midX, y: bounds.midY))?.item, index != current {
            current = index
            model.reached(index, paged: config.mode.isPaged)
            preload(around: index)
        }
        rememberSpot()
        // On long strips, a chapter counts as read once the card after it appears.
        if !config.mode.isPaged, let low = collection.indexPathForItem(at: CGPoint(x: bounds.midX, y: bounds.maxY - 40))?.item,
           case .transition(let key, _) = items[low] { model.finish(key) }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in: view)
        let x = p.x / view.bounds.width, y = p.y / view.bounds.height
        var step = 0
        switch config.taps {
        case .standard: step = x < 0.3 ? -1 : (x > 0.7 ? 1 : 0)
        case .lShaped: step = y < 0.25 || (x < 0.3 && y < 0.7) ? -1 : (y > 0.75 || x > 0.7 ? 1 : 0)
        case .edges: step = x < 0.25 || x > 0.75 ? 1 : 0
        case .off: step = 0
        }
        // In right-to-left mode the left side moves forward.
        if config.mode == .rightToLeft, config.taps == .standard { step = -step }
        if step == 0 { onMenu() } else { perform(.turn(step)) }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if config.mode.isPaged {
            (collection.cellForItem(at: IndexPath(item: current, section: 0)) as? PageCell)?.toggleZoom(gesture)
        } else { zoomView.toggleZoom(at: gesture.location(in: collection)) }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView === zoomView ? collection : nil }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        ImagePipeline.shared.clearMemory()
    }
}

extension UIScrollView {
    /// Double tap: zoom to twice the size around the finger, or back out.
    func toggleZoom(at point: CGPoint) {
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        // Points inside a scrolling strip include how far it has scrolled.
        let origin = (delegate?.viewForZooming?(in: self) as? UIScrollView)?.contentOffset ?? .zero
        let size = CGSize(width: bounds.width / 2, height: bounds.height / 2)
        zoom(to: CGRect(x: point.x - origin.x - size.width / 2, y: point.y - origin.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

/// One page, with a spinner while loading and a retry button when it fails.
final class PageCell: UICollectionViewCell, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let picture = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let retry = UIButton(configuration: .gray())
    private var task: Task<Void, Never>?
    private var reload: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        retry.configuration?.title = "Tap to retry"
        retry.configuration?.image = UIImage(systemName: "arrow.clockwise")
        retry.configuration?.imagePadding = 6
        retry.addAction(UIAction { [weak self] _ in self?.reload?() }, for: .touchUpInside)
        contentView.addSubview(scroll)
        scroll.addSubview(picture)
        contentView.addSubview(spinner)
        contentView.addSubview(retry)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = contentView.bounds.size
        if scroll.bounds.size != size {
            scroll.zoomScale = 1
            scroll.frame = contentView.bounds
            picture.frame = scroll.bounds
            scroll.contentSize = size
        }
        spinner.center = CGPoint(x: size.width / 2, y: size.height / 2)
        retry.sizeToFit()
        retry.center = spinner.center
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        picture.image = nil
        scroll.zoomScale = 1
    }

    func show(_ request: ImageRequest, number: Int, zoomable: Bool, dark: Bool, onImage: @escaping (UIImage) -> Void) {
        task?.cancel()
        scroll.maximumZoomScale = zoomable ? 4 : 1
        // Scrolling modes let the strip handle every drag.
        scroll.isUserInteractionEnabled = zoomable
        spinner.color = dark ? .white : .gray
        retry.isHidden = true
        picture.accessibilityLabel = "Page \(number)"
        reload = { [weak self] in self?.show(request, number: number, zoomable: zoomable, dark: dark, onImage: onImage) }
        if let image = ImagePipeline.shared.cached(request) {
            picture.image = image
            spinner.stopAnimating()
            // Sizes cannot change while the list is asking for cells.
            DispatchQueue.main.async { onImage(image) }
            return
        }
        spinner.startAnimating()
        task = Task { [weak self] in
            do {
                let image = try await ImagePipeline.shared.image(request)
                guard !Task.isCancelled else { return }
                self?.picture.image = image
                self?.spinner.stopAnimating()
                onImage(image)
            } catch {
                guard !Task.isCancelled else { return }
                self?.spinner.stopAnimating()
                self?.retry.isHidden = false
            }
        }
    }

    func toggleZoom(_ gesture: UITapGestureRecognizer) { scroll.toggleZoom(at: gesture.location(in: picture)) }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
}

import UIKit

final class ReaderToolbarView: UIView {
    let sliderView = ReaderSliderView()
    let previous = UIButton(type: .system)
    let nextChapterButton = UIButton(type: .system)
    let mode = UIButton(type: .system)
    let rotation = UIButton(type: .system)
    let crop = UIButton(type: .system)
    let settings = UIButton(type: .system)
    private let current = UILabel()
    private let total = UILabel()
    private let navigation = UIStackView()

    var currentPage: Int? { didSet { refresh() } }
    var totalPages: Int? { didSet { refresh() } }

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.96)
        for (button, icon, label) in [
            (previous, "backward.end.fill", "上一话"), (nextChapterButton, "forward.end.fill", "下一话"),
            (mode, "book", "阅读模式"), (rotation, "rotate.right", "屏幕方向"),
            (crop, "crop", "裁剪白边"), (settings, "gearshape", "阅读设置")
        ] {
            button.setImage(UIImage(systemName: icon), for: .normal)
            button.accessibilityLabel = label
            button.heightAnchor.constraint(equalToConstant: 48).isActive = true
        }
        for button in [previous, nextChapterButton] {
            button.widthAnchor.constraint(equalToConstant: 52).isActive = true
        }
        for label in [current, total] {
            label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
            label.textAlignment = .center
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        }
        sliderView.semanticContentAttribute = .playback
        sliderView.heightAnchor.constraint(equalToConstant: 12).isActive = true
        navigation.spacing = 6
        navigation.alignment = .center
        navigation.semanticContentAttribute = .forceLeftToRight
        let tools = UIStackView(arrangedSubviews: [mode, rotation, crop, settings])
        tools.distribution = .fillEqually
        for row in [navigation, tools] {
            addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            navigation.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 10),
            navigation.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -10),
            tools.topAnchor.constraint(equalTo: navigation.bottomAnchor),
            tools.widthAnchor.constraint(equalTo: navigation.widthAnchor, multiplier: 0.9),
            tools.centerXAnchor.constraint(equalTo: navigation.centerXAnchor)
        ])
        arrange(rtl: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func arrange(rtl: Bool) {
        for v in navigation.arrangedSubviews { v.removeFromSuperview() }
        let views: [UIView] = [previous, current, sliderView, total, nextChapterButton]
        for v in (rtl ? Array(views.reversed()) : views) { navigation.addArrangedSubview(v) }
        previous.setImage(UIImage(systemName: rtl ? "forward.end.fill" : "backward.end.fill"), for: .normal)
        nextChapterButton.setImage(UIImage(systemName: rtl ? "backward.end.fill" : "forward.end.fill"), for: .normal)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !isHidden, alpha > 0.01, sliderView.isEnabled,
           sliderView.bounds.insetBy(dx: 0, dy: -16).contains(convert(point, to: sliderView)) { return sliderView }
        return super.hitTest(point, with: event)
    }
    func displayPage(_ page: Int) {
        current.text = String(min(max(1, page), totalPages ?? 1))
    }
    private func refresh() {
        total.text = totalPages.map { String($0) }
        sliderView.isEnabled = (totalPages ?? 0) > 1
        displayPage(currentPage ?? 1)
    }
    func updateSliderPosition() {
        guard let currentPage, let totalPages else { return }
        sliderView.move(toValue: CGFloat(currentPage - 1) / max(CGFloat(totalPages - 1), 1))
    }
}

import AppKit

// --- Порт на macOS 10.15 (Catalina) ---
//
// NSGlassEffectView — API macOS 26 (Тahoу, «liquid glass»). На 10.15 его нет,
// поэтому стеклянные поверхности (LensView, фон палитры, backdrop'ы) рисуются
// на NSVisualEffectView (10.10+): тот же vibrant-подход, что приложение уже
// использует для материала .finder (см. BrowserWindowController) и для
// не-стеклянных backdrop'ов (StatusCenter).
// не final: от него наследуется LensView (Theme.swift)
@MainActor
class GlassView: NSVisualEffectView {
    enum Style {
        case regular
        case clear
    }

    var style: Style = .regular {
        didSet { applyStyle() }
    }

    var cornerRadius: CGFloat = 0 {
        didSet { applyCornerRadius() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        prepare()
    }

    convenience init() {
        self.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func prepare() {
        wantsLayer = true
        applyStyle()
        applyCornerRadius()
    }

    private func applyStyle() {
        material = .sidebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        // .clear у стекла — почти прозрачная линза; на effect-view это полупрозрачность
        alphaValue = style == .clear ? 0.55 : 1.0
    }

    private func applyCornerRadius() {
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = cornerRadius > 0
    }
}
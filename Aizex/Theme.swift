import UIKit

/// Colors carried over from the Android build.
enum Theme {
    static let accent = UIColor(red: 8.0 / 255.0, green: 127.0 / 255.0, blue: 140.0 / 255.0, alpha: 1.0)
    static let topBarBackground = UIColor(red: 245.0 / 255.0, green: 249.0 / 255.0, blue: 250.0 / 255.0, alpha: 1.0)
    static let ink = UIColor(red: 22.0 / 255.0, green: 56.0 / 255.0, blue: 61.0 / 255.0, alpha: 1.0)
}

/// A 2-point progress bar matching the Android `ProgressBar` beneath the toolbar.
final class LinearProgressBar: UIView {
    private let fillView = UIView()
    private var progressValue: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        fillView.backgroundColor = Theme.accent
        fillView.isUserInteractionEnabled = false
        addSubview(fillView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setProgress(_ value: Float) {
        progressValue = CGFloat(max(0, min(1, value)))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fillView.frame = CGRect(x: 0, y: 0, width: bounds.width * progressValue, height: bounds.height)
    }
}

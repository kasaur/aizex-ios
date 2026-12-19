import UIKit

/// A small, non-blocking message capsule used instead of Android's Toast.
final class ToastView: UIView {
    private let messageLabel = UILabel()
    private var hideWorkItem: DispatchWorkItem?
    private var currentMessageID = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        alpha = 0
        backgroundColor = UIColor(white: 0.0, alpha: 0.82)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isUserInteractionEnabled = false

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.textColor = .white
        messageLabel.font = .systemFont(ofSize: 15)
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        addSubview(messageLabel)

        NSLayoutConstraint.activate([
            messageLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            messageLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            messageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            messageLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ message: String, duration: TimeInterval = 2.6) {
        hideWorkItem?.cancel()
        let messageID = UUID()
        currentMessageID = messageID

        layer.removeAllAnimations()
        messageLabel.text = message
        isHidden = false
        alpha = 1
        superview?.bringSubviewToFront(self)
        UIAccessibility.post(notification: .announcement, argument: message)

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.currentMessageID == messageID else { return }
            UIView.animate(withDuration: 0.25, animations: {
                self.alpha = 0
            }, completion: { _ in
                if self.currentMessageID == messageID {
                    self.isHidden = true
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

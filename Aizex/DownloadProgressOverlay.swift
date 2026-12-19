import UIKit

/// Modal-looking, in-window overlay shown while a file is downloading.
///
/// It deliberately is not a `UIAlertController`: keeping this flow out of the
/// view-controller presentation queue lets the download continue while web
/// dialogs are queued behind it.
final class DownloadProgressOverlay: UIView {
    var onCancel: (() -> Void)?

    private let cardView = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let cancelButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(white: 0.0, alpha: 0.34)
        isHidden = true
        accessibilityViewIsModal = true

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = .white
        cardView.layer.cornerRadius = 16
        cardView.layer.cornerCurve = .continuous
        addSubview(cardView)

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        cardView.addSubview(stack)

        spinner.color = Theme.accent
        spinner.hidesWhenStopped = true
        spinner.isAccessibilityElement = false

        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.ink
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.text = "正在保存文件"

        messageLabel.font = .preferredFont(forTextStyle: .subheadline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .darkGray
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.text = "下载完成后会选择保存位置。请保持 App 开启。"

        var configuration = UIButton.Configuration.plain()
        configuration.title = "取消下载"
        configuration.baseForegroundColor = .systemRed
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 16, weight: .medium)
            return outgoing
        }
        cancelButton.configuration = configuration
        cancelButton.accessibilityLabel = "取消下载"
        cancelButton.addAction(UIAction { [weak self] _ in
            self?.onCancel?()
        }, for: .touchUpInside)

        stack.addArrangedSubview(spinner)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(messageLabel)
        stack.addArrangedSubview(cancelButton)

        let preferredWidth = cardView.widthAnchor.constraint(equalToConstant: 300)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            preferredWidth,

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -22)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard isHidden else { return }
        spinner.startAnimating()
        isHidden = false
        UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
    }

    func hide() {
        guard !isHidden else { return }
        spinner.stopAnimating()
        isHidden = true
    }
}

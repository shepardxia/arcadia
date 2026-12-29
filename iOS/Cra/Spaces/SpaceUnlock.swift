import CraCore
import LocalAuthentication
import UIKit

/// iOS's own Face ID or Touch ID prompt for a locked space (Discussion #929). `deviceOwnerAuthentication` takes the
/// passcode wherever Face ID is missing, off, locked out or fails, so nobody is kept out by a sensor. Cra never sees it.
enum SpaceUnlock {
    /// `-CraSpaceLockAnswer yes|no|noPasscode`: what a UI test answers in place of a person; `no,yes` answers the first
    /// prompt no and the rest yes. Only with a data folder of the test's own.
    private enum TestAnswer: String { case yes, no, noPasscode }
    private static var testAnswers: [TestAnswer] = LaunchOptions.value("CraDataDir") == nil ? []
        : (LaunchOptions.value("CraSpaceLockAnswer") ?? "").split(separator: ",").compactMap { TestAnswer(rawValue: String($0)) }

    /// The prompt on screen: a second tap on Unlock doesn't stack another. It takes the front from Cra, so the app
    /// switcher's cover waits meanwhile.
    private static var asking: LAContext?
    static var isAsking: Bool { asking != nil }

    private static func check() -> SpaceLock.Check {
        switch testAnswers.first {
        case .noPasscode: return .noPassword
        case .yes, .no: return .canAsk
        case nil: break
        }
        var error: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { return .canAsk }
        return error?.domain == LAError.errorDomain && error?.code == LAError.passcodeNotSet.rawValue ? .noPassword : .failed
    }

    /// `opened` runs when the person proved it's them, and at once on a phone with no passcode to ask for.
    static func ask(_ reason: String, opened: @escaping () -> Void) {
        if SpaceLock.opensUnasked(check()) { return opened() }
        if let answer = testAnswers.first {
            if testAnswers.count > 1 { testAnswers.removeFirst() }
            if answer == .yes { opened() }
            return
        }
        guard asking == nil else { return }
        let context = LAContext()
        asking = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { passed, _ in
            DispatchQueue.main.async {
                asking = nil
                if passed { opened() }
            }
        }
    }
}

/// What stands in place of a page whose space is locked: a lock, the space's name and Unlock, as on the Mac.
final class LockedPageView: UIView {
    static let fill = UIColor.systemBackground
    var unlock: () -> Void = {}
    private let title = UILabel()
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.fill
        accessibilityIdentifier = "locked-page"
        let glyph = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)))
        glyph.tintColor = .secondaryLabel
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .label
        title.textAlignment = .center
        title.numberOfLines = 2
        title.accessibilityIdentifier = "locked-page-title"
        var look = UIButton.Configuration.gray()
        look.title = L10n.tr("Unlock")
        look.baseForegroundColor = .label
        look.cornerStyle = .capsule
        look.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 28, bottom: 12, trailing: 28)
        button.configuration = look
        button.accessibilityIdentifier = "locked-page-unlock"
        button.addAction(UIAction { [weak self] _ in self?.unlock() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [glyph, title, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.setCustomSpacing(22, after: title)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `name` is nil while the Mac's sidebar hasn't been read.
    func show(space name: String?) {
        title.text = name.map { L10n.tr("“\($0)” is locked") } ?? L10n.tr("This space is locked")
        button.accessibilityLabel = name.map { L10n.tr("Unlock “\($0)”") }
    }
}

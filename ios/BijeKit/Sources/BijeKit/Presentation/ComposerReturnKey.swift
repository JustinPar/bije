/// Return in the composer on the Mac: Return sends, Shift+Return or Option+Return breaks the line
/// (the iPhone's keyboard always breaks the line; it sends with the button).
public enum ComposerReturnKey {
    public enum Outcome: Equatable, Sendable {
        case send
        case newline
    }

    public static func outcome(shift: Bool, option: Bool) -> Outcome {
        shift || option ? .newline : .send
    }
}

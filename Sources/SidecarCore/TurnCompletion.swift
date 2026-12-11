import Foundation

/// What to do with the assistant bubble when a turn ends.
///
/// Stopping during thinking or reasoning leaves no answer text yet. That bubble
/// still has to be finalized, because its pulsing "thinking" dots are owned by
/// the streaming state and would otherwise animate forever. Only a turn that
/// produced neither text, reasoning, nor a tool step is discarded.
public enum TurnCompletion {
    public enum Action: Equatable {
        case discard
        case render
    }

    public static func action(hasText: Bool, hasContent: Bool) -> Action {
        hasText || hasContent ? .render : .discard
    }
}

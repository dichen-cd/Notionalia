import Foundation
import ApplicationServices

/// Watches a process's windows for move/resize/focus changes.
///
/// Move and resize notifications are registered on each window element (they
/// do not bubble to the application element); focus changes are registered on
/// the application. `refreshWindows()` re-subscribes after a window is added.
public final class AXWindowObserver {
    private final class CallbackBox {
        let onChange: () -> Void
        init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    }

    private let pid: pid_t
    private let box: CallbackBox
    private let app: AXUIElement
    private var observer: AXObserver?
    private var windows: [AXUIElement] = []
    private var running = false
    private var sourceAdded = false

    /// `onChange` is always delivered on the main queue.
    public init?(pid: pid_t, onChange: @escaping () -> Void) {
        self.pid = pid
        self.box = CallbackBox(onChange)
        self.app = AXUIElementCreateApplication(pid)

        var created: AXObserver?
        let error = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(refcon).takeUnretainedValue()
            if Thread.isMainThread {
                box.onChange()
            } else {
                DispatchQueue.main.async { box.onChange() }
            }
        }, &created)
        guard error == .success, let created else { return nil }
        observer = created
    }

    deinit {
        stop()
    }

    public func start() {
        guard !running, let observer else { return }
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        sourceAdded = true
        AXObserverAddNotification(observer, app,
                                  kAXFocusedWindowChangedNotification as CFString,
                                  Unmanaged.passUnretained(box).toOpaque())
        refreshWindows()
        running = true
    }

    public func stop() {
        guard let observer else { return }
        for window in windows {
            AXObserverRemoveNotification(observer, window,
                                         kAXWindowMovedNotification as CFString)
            AXObserverRemoveNotification(observer, window,
                                         kAXWindowResizedNotification as CFString)
        }
        AXObserverRemoveNotification(observer, app,
                                     kAXFocusedWindowChangedNotification as CFString)
        if sourceAdded {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),
                                  AXObserverGetRunLoopSource(observer), .commonModes)
            sourceAdded = false
        }
        windows = []
        running = false
    }

    /// Re-subscribes to the current set of windows. Call after a focus change,
    /// a new window appearing, or when the timer notices a missing window.
    public func refreshWindows() {
        guard let observer else { return }
        for window in windows {
            AXObserverRemoveNotification(observer, window,
                                         kAXWindowMovedNotification as CFString)
            AXObserverRemoveNotification(observer, window,
                                         kAXWindowResizedNotification as CFString)
        }
        windows = AX.windowElements(pid: pid)
        let context = Unmanaged.passUnretained(box).toOpaque()
        for window in windows {
            AXObserverAddNotification(observer, window,
                                      kAXWindowMovedNotification as CFString, context)
            AXObserverAddNotification(observer, window,
                                      kAXWindowResizedNotification as CFString, context)
        }
    }
}

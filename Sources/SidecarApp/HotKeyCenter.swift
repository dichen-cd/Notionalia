import Foundation
import Carbon.HIToolbox
import SidecarCore

/// Global hotkey via Carbon `RegisterEventHotKey`, which needs no Input
/// Monitoring permission and does not interfere with the focused app.
final class HotKeyCenter {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onFire: (() -> Void)?
    private let signature: OSType = 0x53434452 // 'SCDR'

    deinit {
        unregister()
    }

    @discardableResult
    func register(_ spec: HotKeySpec, onFire: @escaping () -> Void) -> Bool {
        unregister()
        self.onFire = onFire

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, refcon in
            guard let refcon else { return OSStatus(eventNotHandledErr) }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(refcon).takeUnretainedValue()
            center.onFire?()
            return noErr
        }, 1, &eventType, context, &handlerRef)
        guard installStatus == noErr else {
            Log.write("hotkey: InstallEventHandler failed (\(installStatus))")
            return false
        }

        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        guard status == noErr else {
            Log.write("hotkey: RegisterEventHotKey failed for \(spec.display) (\(status))")
            hotKeyRef = nil
            return false
        }
        Log.write("hotkey: registered \(spec.display)")
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}

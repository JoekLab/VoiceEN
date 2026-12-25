import AppKit
import CoreGraphics

/// Only modifier transitions are observed. Compare aggregate input counters
/// at press/release to exclude chords and Ctrl-clicks, without reading typed keys.
struct CtrlTap {
    private var down: (code: UInt16, time: TimeInterval, otherEvents: [UInt32])?
    private(set) var heldTooLong = false
    static let modifiers:NSEvent.ModifierFlags = [.control,.option,.command,.shift,.function]
    static func counters() -> [UInt32] {
        let types:[CGEventType] = [.keyDown,.keyUp,.leftMouseDown,.rightMouseDown,.otherMouseDown,.leftMouseUp,.rightMouseUp,.otherMouseUp,.scrollWheel,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged]
        return types.map { CGEventSource.counterForEventType(.combinedSessionState, eventType:$0) }
    }
    mutating func observe(code:UInt16, flags:NSEvent.ModifierFlags, time:TimeInterval, counts:[UInt32], mouse:Bool=false) -> Bool {
        heldTooLong=false
        let prev=down
        down=nil
        let m=flags.intersection(Self.modifiers)
        guard code==59 || code==62, !mouse else{return false}
        if m == .control {
            if prev == nil { down=(code,time,counts) }
            return false
        }
        guard m.isEmpty,let prev,prev.code==code,time>prev.time,counts==prev.otherEvents else{return false}
        heldTooLong = time-prev.time >= 0.53
        return !heldTooLong
    }
}

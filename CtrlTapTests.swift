import AppKit
@main struct CtrlTapTests {
 static func main() {
    var t=CtrlTap()
    func event(_ code:UInt16,_ flags:NSEvent.ModifierFlags,_ ts:TimeInterval,_ c:[UInt32]=[1,1],_ mouse:Bool=false)->Bool{
        t.observe(code:code,flags:flags,time:ts,counts:c,mouse:mouse)
    }
    for code:UInt16 in [59,62] {
        precondition(!event(code,.control,1));precondition(event(code,[],1.12))
        precondition(!event(code,.control,2));precondition(!event(code,[],2.72))
        precondition(t.heldTooLong)
        precondition(!event(code,.control,2.8) && !t.heldTooLong)
        precondition(event(code,[],2.94) && !t.heldTooLong)
        precondition(!event(code,.control,20));precondition(!event(code,[],21,[2,1]) && !t.heldTooLong)
        precondition(!event(code,.control,22));precondition(!event(code,[],23,[1,2],true) && !t.heldTooLong)
        precondition(!event(code,.control,3));precondition(!event(code,[],3.15,[2,1]))
        precondition(!event(code,.control,4));precondition(!event(code,[],4.15,[1,2]))
        precondition(!event(code,.control,5));precondition(!event(58,[.option,.control],5.1));precondition(!event(58,.control,5.2));precondition(!event(code,[],5.34))
        precondition(!event(code,[.shift,.control],6));precondition(!event(code,.shift,6.18))
        precondition(!event(code,[.capsLock,.control],7));precondition(event(code,.capsLock,7.2))
        precondition(!event(code,.control,8));precondition(!event(code,[],8.23,[1,1],true))
        precondition(!event(code,[],9))
    }
    precondition(!event(59,.control,10));precondition(!event(62,.control,10.05));precondition(!event(62,.control,10.12));precondition(!event(59,[],10.2))
    print("PASS: left/right Ctrl, chord and mouse exclusion, hold, Caps Lock, dual Ctrl")
 }
}

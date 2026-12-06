import AppKit
@main struct GestureChecks {
    static func main() {
        let gestures = Gestures()
        var singles = 0, doubles = 0, drops = 0, moved = CGPoint.zero
        gestures.single = { singles += 1 }; gestures.double = { doubles += 1 }
        gestures.dropped = { drops += 1 }; gestures.move = { moved = $0 }
        func click(_ count:Int) {
            gestures.press(at:.zero,windowOrigin:.zero); gestures.release(clickCount:count)
        }
        func wait() { RunLoop.main.run(until:Date().addingTimeInterval(NSEvent.doubleClickInterval+0.1)) }
        click(1); wait(); precondition(singles == 1)
        click(1); click(2); wait(); precondition(singles == 1 && doubles == 1)
        gestures.press(at:CGPoint(x:10,y:20),windowOrigin:CGPoint(x:40,y:50))
        gestures.drag(to:CGPoint(x:16,y:35)); gestures.release(clickCount:1); wait()
        precondition(drops == 1 && singles == 1 && moved == CGPoint(x:46,y:65))
        click(1); gestures.cancelClick(); wait(); precondition(singles == 1)
        print("PASS single, double without stray single, drag delta & drop without click, context cancels single")
    }
}

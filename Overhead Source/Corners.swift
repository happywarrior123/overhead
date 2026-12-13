import AppKit

private final class Corner: NSView {
    let left:Bool
    init(left:Bool,side:CGFloat){ self.left = left;super.init(frame:NSRect(x:0,y:0,width:side,height:side)) }
    required init?(coder:NSCoder){nil}
    override func draw(_ dirtyRect:NSRect) {
        let w = bounds.width, path = NSBezierPath()
        path.move(to:NSPoint(x:left ? 0 : w,y:0))
        path.line(to:NSPoint(x:left ? w : 0,y:0))
        path.appendArc(withCenter:NSPoint(x:left ? w : 0,y:w),radius:w,startAngle:270,endAngle:left ? 180 : 360,clockwise:left)
        path.close();NSColor.black.setFill();path.fill()
    }
}
final class Corners {
    var windows = [NSWindow]()
    func update(_ active:Bool) {
        for w in windows {w.orderOut(nil)};windows = []
        guard active else {return}
        let size:CGFloat = 13
        for screen in NSScreen.screens {
            for left in [true,false] {
                let frame = NSRect(x:left ? screen.frame.minX : screen.frame.maxX-size,y:screen.frame.minY,width:size,height:size)
                let w = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
                w.backgroundColor = .clear;w.isOpaque = false;w.hasShadow = false;w.ignoresMouseEvents = true
                w.level = .statusBar;w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
                w.contentView = Corner(left:left,side:size);w.orderFrontRegardless();windows.append(w)
            }
        }
    }
}

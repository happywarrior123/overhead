import SwiftUI
import AppKit

struct AccessoryGlyph: View {
    let symbol: String
    let spatial: Bool
    var size: CGFloat = 20
    var fallback: Color = .secondary

    var body: some View {
        if spatial,let parts = DeviceRender.parts(for:symbol) {
            // Apple's own product renders, shrunk to a miniature of the real device.
            HStack(spacing:symbol == "airpods.pro" ? -size * 0.08 : size * 0.03) {
                ForEach(parts.indices,id:\.self) { index in
                    Image(nsImage:parts[index])
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                }
            }
            .shadow(color:.black.opacity(0.35),radius:0.8,x:0,y:0.6)
            .frame(width:(size + 3) * 1.25,height:size + 3)
            .accessibilityHidden(true)
        } else if spatial && ["airpods","airpods.pro","airpods.max"].contains(symbol) {
            // Drawn stand-ins, for a macOS that no longer ships the product renders.
            Canvas { context, frame in
                var context = context
                context.scaleBy(x:frame.width/32,y:frame.height/32)
                // A soft contact shadow under the whole glyph.
                context.addFilter(.shadow(color:.black.opacity(0.35),radius:0.9,x:0,y:0.7))
                if symbol == "airpods.max" {
                    maxHeadphones(context)
                } else {
                    // Left bud, then the right bud mirrored, facing each other like Apple's art.
                    bud(context,pro:symbol == "airpods.pro",origin:CGPoint(x:2,y:2))
                    var mirrored = context
                    mirrored.translateBy(x:32,y:0)
                    mirrored.scaleBy(x:-1,y:1)
                    bud(mirrored,pro:symbol == "airpods.pro",origin:CGPoint(x:2,y:2))
                }
            }
            .frame(width:size+3,height:size+3)
            .accessibilityHidden(true)
        } else {
            Image(systemName:symbol)
                .font(.system(size:size,weight:.medium))
                .foregroundStyle(fallback)
                .accessibilityHidden(true)
        }
    }

    /// Glossy white plastic: bright on the upper left, shading to gray at the lower right.
    private static let plastic = Gradient(stops:[.init(color:.white,location:0),.init(color:Color(white:0.93),location:0.45),
                                                 .init(color:Color(white:0.7),location:0.85),.init(color:Color(white:0.55),location:1)])
    private static let aluminum = Gradient(stops:[.init(color:Color(white:0.93),location:0),.init(color:Color(white:0.78),location:0.4),
                                                  .init(color:Color(white:0.62),location:0.75),.init(color:Color(white:0.82),location:1)])

    private func fill(_ context: GraphicsContext,_ path: Path,_ gradient: Gradient,_ rect: CGRect) {
        context.fill(path,with:.linearGradient(gradient,startPoint:CGPoint(x:rect.minX,y:rect.minY),
                                               endPoint:CGPoint(x:rect.maxX,y:rect.maxY)))
    }

    /// One earbud (the left one, facing the middle): a rounded head with its speaker grille
    /// (and a silicone tip on the Pro) toward the other bud, and a stem going down on the
    /// outside, angled slightly outward, with a microphone at the end.
    private func bud(_ context: GraphicsContext,pro: Bool,origin o: CGPoint) {
        var c = context
        c.translateBy(x:o.x,y:o.y)
        let stemLength: CGFloat = pro ? 13 : 16.5
        let stemWidth: CGFloat = pro ? 4.3 : 3.9
        var stem = c
        stem.translateBy(x:2.4,y:8.6)
        stem.rotate(by:.degrees(5))
        let stemRect = CGRect(x:0,y:0,width:stemWidth,height:stemLength)
        fill(stem,Path(roundedRect:stemRect,cornerRadius:stemWidth/2),Self.plastic,stemRect)
        stem.stroke(Path(roundedRect:stemRect,cornerRadius:stemWidth/2),with:.color(.white.opacity(0.4)),lineWidth:0.35)
        // Silver end cap with the microphone.
        let cap = CGRect(x:0.35,y:stemLength - 1.5,width:stemWidth - 0.7,height:1.3)
        stem.fill(Path(roundedRect:cap,cornerRadius:0.65),with:.color(Color(white:0.6)))
        stem.fill(Path(ellipseIn:CGRect(x:stemWidth/2 - 0.5,y:stemLength - 1.3,width:1,height:0.8)),with:.color(.black.opacity(0.55)))
        if pro {
            // The force sensor: a faint groove along the stem.
            stem.stroke(Path(roundedRect:CGRect(x:stemWidth/2 - 0.45,y:2.6,width:0.9,height:4.4),cornerRadius:0.45),
                        with:.color(.black.opacity(0.14)),lineWidth:0.45)
        }
        let head = pro ? CGRect(x:1.2,y:1.6,width:10.6,height:10.4) : CGRect(x:0.8,y:1.2,width:11.6,height:11.2)
        // Silicone tip on the Pro, poking out toward the middle behind the head.
        if pro {
            let tip = CGRect(x:head.maxX - 3.4,y:head.minY + 2.2,width:5.4,height:6.4)
            fill(c,Path(ellipseIn:tip),Gradient(colors:[Color(white:0.9),Color(white:0.64)]),tip)
            c.stroke(Path(ellipseIn:tip.insetBy(dx:1.3,dy:1.5)),with:.color(.black.opacity(0.2)),lineWidth:0.55)
        }
        fill(c,Path(ellipseIn:head),Self.plastic,head)
        c.stroke(Path(ellipseIn:head),with:.color(.white.opacity(0.5)),lineWidth:0.4)
        // Speaker grille toward the middle.
        let grille = pro ? CGRect(x:head.maxX - 3.9,y:head.midY - 1.9,width:2.8,height:3.6)
                         : CGRect(x:head.maxX - 3.4,y:head.midY - 2.4,width:2.6,height:4.4)
        c.fill(Path(ellipseIn:grille),with:.color(.black.opacity(0.74)))
        c.stroke(Path(ellipseIn:grille),with:.color(Color(white:0.55).opacity(0.7)),lineWidth:0.3)
        // The proximity sensor near the top, and a gloss highlight.
        c.fill(Path(ellipseIn:CGRect(x:head.minX + 2,y:head.minY + 1.6,width:1.8,height:1.2)),with:.color(.black.opacity(0.3)))
        c.fill(Path(ellipseIn:CGRect(x:head.minX + 3.4,y:head.minY + 0.8,width:head.width * 0.4,height:head.height * 0.2)),
               with:.color(.white.opacity(0.85)))
    }

    /// AirPods Max: a mesh canopy under a steel headband, telescoping arms and two aluminum cups
    /// with dark cushions; the right cup carries the Digital Crown.
    private func maxHeadphones(_ c: GraphicsContext) {
        var band = Path()
        band.move(to:CGPoint(x:6.5,y:14))
        band.addCurve(to:CGPoint(x:25.5,y:14),control1:CGPoint(x:6.5,y:-1.5),control2:CGPoint(x:25.5,y:-1.5))
        c.stroke(band,with:.linearGradient(Gradient(colors:[Color(white:0.95),Color(white:0.6)]),
                                           startPoint:CGPoint(x:16,y:2),endPoint:CGPoint(x:16,y:8)),
                 style:StrokeStyle(lineWidth:2.4,lineCap:.round))
        var canopy = Path()
        canopy.move(to:CGPoint(x:8.6,y:13))
        canopy.addCurve(to:CGPoint(x:23.4,y:13),control1:CGPoint(x:8.6,y:2.4),control2:CGPoint(x:23.4,y:2.4))
        c.stroke(canopy,with:.color(Color(white:0.38)),style:StrokeStyle(lineWidth:1.8,lineCap:.round,dash:[0.6,0.35]))
        for x in [6.5,25.5] {
            c.stroke(Path {$0.move(to:CGPoint(x:x,y:13));$0.addLine(to:CGPoint(x:x,y:17))},
                     with:.color(Color(white:0.72)),style:StrokeStyle(lineWidth:1.1,lineCap:.round))
        }
        for (x,inner) in [(2.2,9.6),(20.6,20.6)] {
            let cup = CGRect(x:x,y:16,width:9.2,height:13.5)
            fill(c,Path(roundedRect:cup,cornerRadius:3.6),Self.aluminum,cup)
            c.stroke(Path(roundedRect:cup,cornerRadius:3.6),with:.color(.white.opacity(0.45)),lineWidth:0.4)
            // The cushion on the inner side.
            let cushion = CGRect(x:inner,y:16.8,width:1.8,height:11.9)
            c.fill(Path(roundedRect:cushion,cornerRadius:0.9),with:.color(Color(white:0.2)))
        }
        // Digital Crown and noise control button on the right cup.
        c.fill(Path(roundedRect:CGRect(x:26.6,y:15.1,width:2.2,height:1.4),cornerRadius:0.5),with:.color(Color(white:0.7)))
        c.fill(Path(roundedRect:CGRect(x:23.2,y:15.5,width:1.6,height:0.9),cornerRadius:0.4),with:.color(Color(white:0.6)))
    }
}

/// The product renders macOS itself shows in AirPods settings, loaded from the system frameworks
/// (nothing is copied into the app). Each is a list of images shown side by side.
enum DeviceRender {
    private static let headphoneUI = "/System/Library/PrivateFrameworks/HeadphoneCommonUIKit.framework"
    private static let headphoneAssets = "/System/Library/PrivateFrameworks/HeadphoneAssets.framework"
    /// Bundle and image names per glyph: AirPods Pro 2 (B698), AirPods 4 (B768), AirPods Max (B515).
    static let sources: [String: (bundle: String,names: [String])] = [
        "airpods.pro": (headphoneUI,["B698-Right","B698-Left"]),
        "airpods": (headphoneUI,["B768-Left","B768-Right"]),
        "airpods.max": (headphoneAssets,["B515d-Default"]),
    ]
    private static var cache: [String: [NSImage]] = [:]
    private static var missing: Set<String> = []

    static func parts(for symbol: String) -> [NSImage]? {
        if let images = cache[symbol] {return images}
        guard !missing.contains(symbol),let source = sources[symbol],let bundle = Bundle(path:source.bundle) else {return nil}
        let images = source.names.compactMap {bundle.image(forResource:$0)}
        guard images.count == source.names.count else {missing.insert(symbol); return nil}
        cache[symbol] = images
        return images
    }
}

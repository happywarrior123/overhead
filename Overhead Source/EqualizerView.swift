import SwiftUI

/// The equalizer in Settings: a glowing waveform of the music playing, with the five bands as
/// round handles on a curve through it. Drag a handle up or down (±12 dB, in 0.5 dB steps).
///
/// The bars follow the music when Live Waveform is on (General): each bar shows the level of its
/// part of the spectrum, bass on the left and treble on the right, lined up so each handle sits
/// over its own frequency. Without it, the bars sway gently while something plays. The bars are
/// drawn taller where a band is boosted and shorter where it's cut, so the curve's effect shows.
struct EqualizerWave: View {
    @ObservedObject var desk: Desk
    /// For previews and tests: fixed bar levels instead of the live or animated ones.
    var frozenLevels: [Double]? = nil
    @State private var dragging: Int?

    static let barCount = 54
    static let labels = ["SUB","LOW","MID","PRES","AIR"]
    /// Where each band sits across the width.
    static func bandX(_ index: Int,width: CGFloat) -> CGFloat {width * (0.1 + 0.2 * CGFloat(index))}

    private let plotHeight: CGFloat = 228
    private var enabled: Bool {desk.eqEnabled}

    var body: some View {
        VStack(spacing:14) {
            GeometryReader { proxy in
                let size = proxy.size
                ZStack(alignment:.topLeading) {
                    TimelineView(.animation(minimumInterval:1.0/30,paused:frozenLevels != nil || !desk.track.playing)) { timeline in
                        Canvas { context,canvasSize in
                            draw(in:&context,size:canvasSize,time:timeline.date.timeIntervalSinceReferenceDate)
                        }
                    }
                    // The whole column drags its band, not just the dot.
                    ForEach(0..<5,id:\.self) { index in
                        dragColumn(index,size:size)
                    }
                    ForEach(0..<5,id:\.self) { index in
                        handle(index,size:size).allowsHitTesting(false)
                    }
                }
            }
            .frame(height:plotHeight)
            GeometryReader { proxy in
                ForEach(0..<5,id:\.self) { index in
                    Text(Self.labels[index])
                        .font(.system(size:14,weight:.bold))
                        .tracking(0.4)
                        .foregroundStyle(.primary.opacity(dragging == index ? 0.7 : 0.32))
                        .fixedSize()
                        .position(x:Self.bandX(index,width:proxy.size.width),y:proxy.size.height / 2)
                }
            }
            .frame(height:18)
        }
        .saturation(enabled ? 1 : 0)
        .opacity(enabled ? 1 : 0.45)
        .allowsHitTesting(enabled)
        .animation(.easeInOut(duration:0.25),value:enabled)
    }

    // MARK: - Geometry

    private var amplitude: CGFloat {plotHeight / 2 - 22}

    /// The curve's height for a gain: 0 dB in the middle, ±12 dB near the top and bottom.
    private func y(forGain gain: Float,height: CGFloat) -> CGFloat {
        height / 2 - CGFloat(gain) / 12 * amplitude
    }

    /// The EQ curve at x: flat beyond the outer bands, eased between neighbors.
    private func curveGain(at x: CGFloat,width: CGFloat) -> Float {
        let gains = desk.gains
        guard gains.count == 5,width > 0 else {return 0}
        let points = (0..<5).map {Self.bandX($0,width:width)}
        if x <= points[0] {return gains[0]}
        if x >= points[4] {return gains[4]}
        let index = min(3,points.lastIndex(where:{$0 <= x}) ?? 0)
        let t = Float((x - points[index]) / (points[index + 1] - points[index]))
        let eased = (1 - cos(Float.pi * t)) / 2
        return gains[index] + (gains[index + 1] - gains[index]) * eased
    }

    // MARK: - Bars

    /// Each bar's frequency, matching the band frequencies at their handles (log scale between).
    private static let anchors: [(x: Double,hz: Double)] = [(0,25),(0.1,50),(0.3,120),(0.5,1000),(0.7,3500),(0.9,8000),(1,16000)]

    private static func frequency(at fraction: Double) -> Double {
        let index = min(anchors.count - 2,anchors.lastIndex(where:{$0.x <= fraction}) ?? 0)
        let a = anchors[index],b = anchors[index + 1]
        let t = (fraction - a.x) / (b.x - a.x)
        return exp(log(a.hz) + (log(b.hz) - log(a.hz)) * t)
    }

    private func levels(time: Double) -> [Double] {
        if let frozenLevels {return frozenLevels}
        let count = Self.barCount
        if desk.waveformActive {
            var spectrum = [Float](repeating:0,count:Int(OverheadSpectrumBands))
            desk.audioMeter.copySpectrum(&spectrum,count:spectrum.count)
            let span = log(Double(OverheadSpectrumHighHz) / Double(OverheadSpectrumLowHz))
            return (0..<count).map { bar in
                let hz = Self.frequency(at:(Double(bar) + 0.5) / Double(count))
                let position = log(hz / Double(OverheadSpectrumLowHz)) / span * Double(spectrum.count) - 0.5
                let low = max(0,min(spectrum.count - 1,Int(floor(position))))
                let high = min(spectrum.count - 1,low + 1)
                let t = max(0,min(1,position - Double(low)))
                return Double(spectrum[low]) * (1 - t) + Double(spectrum[high]) * t
            }
        }
        // Not listening to the audio: a slow, organic sway while playing, still when paused.
        let motion = desk.track.playing ? time : 0
        return (0..<count).map { bar in
            let i = Double(bar)
            let base = 0.42 + 0.16 * sin(i * 0.37 + 1.3) + 0.1 * sin(i * 0.91 + 0.4)
            let sway = 0.13 * sin(i * 0.53 + motion * 2.3) + 0.08 * sin(i * 1.31 - motion * 3.7)
            return max(0.08,min(1,base + sway))
        }
    }

    private func draw(in context: inout GraphicsContext,size: CGSize,time: Double) {
        let width = size.width,height = size.height
        let count = Self.barCount
        let values = levels(time:time)

        // Dashed guides at each band.
        for index in 0..<5 {
            let x = Self.bandX(index,width:width)
            var guide = Path()
            guide.move(to:CGPoint(x:x,y:4))
            guide.addLine(to:CGPoint(x:x,y:height - 4))
            context.stroke(guide,with:.color(.primary.opacity(0.22)),style:StrokeStyle(lineWidth:1,dash:[3,4]))
        }

        // Bars, centered on the curve, colored from blue at the middle to green at the tips.
        let step = width / CGFloat(count)
        let barWidth = max(2,step * 0.56)
        let reach = amplitude * 1.05
        let gradient = Gradient(stops:[
            .init(color:Color(red:0.62,green:0.93,blue:0.42),location:0),
            .init(color:Color(red:0.40,green:0.90,blue:0.78),location:0.22),
            .init(color:Color(red:0.33,green:0.78,blue:0.98),location:0.4),
            .init(color:Color(red:0.27,green:0.56,blue:1.0),location:0.5),
            .init(color:Color(red:0.33,green:0.78,blue:0.98),location:0.6),
            .init(color:Color(red:0.40,green:0.90,blue:0.78),location:0.78),
            .init(color:Color(red:0.62,green:0.93,blue:0.42),location:1),
        ])
        var bars = [(Path,CGFloat,CGFloat)]()
        for bar in 0..<count {
            let x = step * (CGFloat(bar) + 0.5)
            let gain = curveGain(at:x,width:width)
            let center = y(forGain:gain,height:height)
            // Boosts make bars taller, cuts shorter (about ×2 at +12 dB, ×0.5 at −12 dB).
            let emphasis = pow(2,CGFloat(gain) / 12)
            let half = max(barWidth / 2 + 1,CGFloat(0.12 + 0.88 * values[bar]) * amplitude * 0.8 * emphasis)
            let rect = CGRect(x:x - barWidth / 2,y:center - half,width:barWidth,height:half * 2)
            bars.append((Path(roundedRect:rect,cornerRadius:barWidth / 2),x,center))
        }
        func fill(_ layer: inout GraphicsContext) {
            for (shape,x,center) in bars {
                layer.fill(shape,with:.linearGradient(gradient,startPoint:CGPoint(x:x,y:center - reach),
                                                      endPoint:CGPoint(x:x,y:center + reach)))
            }
        }
        // A soft glow under the bars, then the bars.
        context.drawLayer { glow in
            glow.opacity = 0.55
            glow.addFilter(.blur(radius:6))
            fill(&glow)
        }
        fill(&context)

        // The curve: a soft glow under a bright line, blue at the ends.
        var curve = Path()
        var x: CGFloat = 0
        curve.move(to:CGPoint(x:0,y:y(forGain:curveGain(at:0,width:width),height:height)))
        while x < width {
            x = min(width,x + 2)
            curve.addLine(to:CGPoint(x:x,y:y(forGain:curveGain(at:x,width:width),height:height)))
        }
        let line = Gradient(stops:[
            .init(color:Color(red:0.27,green:0.56,blue:1.0),location:0),
            .init(color:Color(red:0.42,green:0.90,blue:0.66),location:0.09),
            .init(color:Color(red:0.42,green:0.90,blue:0.66),location:0.91),
            .init(color:Color(red:0.27,green:0.56,blue:1.0),location:1),
        ])
        let shading = GraphicsContext.Shading.linearGradient(line,startPoint:.zero,endPoint:CGPoint(x:width,y:0))
        context.drawLayer { glow in
            glow.addFilter(.blur(radius:5))
            glow.stroke(curve,with:shading,style:StrokeStyle(lineWidth:9,lineCap:.round))
        }
        context.stroke(curve,with:shading,style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
    }

    // MARK: - Handles

    private func dragColumn(_ index: Int,size: CGSize) -> some View {
        Color.clear
            .frame(width:size.width * 0.2,height:size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .onChanged { value in
                    dragging = index
                    let raw = Float((size.height / 2 - value.location.y) / amplitude * 12)
                    desk.gain(index,(raw * 2).rounded() / 2)
                }
                .onEnded {_ in dragging = nil})
            .position(x:Self.bandX(index,width:size.width),y:size.height / 2)
            .accessibilityHidden(true)
    }

    private func handle(_ index: Int,size: CGSize) -> some View {
        let gain = desk.gains.indices.contains(index) ? desk.gains[index] : 0
        let held = dragging == index
        let x = Self.bandX(index,width:size.width)
        return ZStack {
            Circle().fill(Color.white.opacity(held ? 0.34 : 0.22)).frame(width:34,height:34).blur(radius:4)
            Circle()
                .fill(RadialGradient(colors:[Color(red:0.66,green:0.95,blue:0.58),Color(red:0.48,green:0.86,blue:0.44)],
                                     center:UnitPoint(x:0.35,y:0.3),startRadius:1,endRadius:13))
                .overlay(Circle().strokeBorder(Color(red:0.36,green:0.72,blue:0.36).opacity(0.6),lineWidth:1))
                .frame(width:22,height:22)
                .shadow(color:Color(red:0.4,green:0.95,blue:0.6).opacity(0.5),radius:held ? 8 : 4)
            if held {
                Text(String(format:"%+.1f dB",gain))
                    .font(.system(size:11,weight:.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal,7).padding(.vertical,3)
                    .background(.black.opacity(0.55),in:Capsule())
                    .offset(y:-28)
                    .fixedSize()
            }
        }
        .scaleEffect(held ? 1.12 : 1)
        .animation(.spring(response:0.25,dampingFraction:0.7),value:held)
        .position(x:x,y:y(forGain:gain,height:size.height))
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("\(equalizerLabels[index]), \(equalizerFrequencies[index]) hertz")
        .accessibilityValue(String(format:"%.1f decibels",gain))
        .accessibilityAdjustableAction { direction in
            if direction == .increment {desk.gain(index,gain + 0.5)}
            if direction == .decrement {desk.gain(index,gain - 0.5)}
        }
    }
}

import SwiftUI

struct NotchWeather {
    struct Conditions: Equatable {
        let name: String
        let icon: String
        let kind: Kind
        enum Kind { case clear, cloudy, overcast, fog, rain, snow, storm, unknown }

        init(code: Int, isDay: Bool) {
            switch code {
            case 0: (name, icon, kind) = ("Clear", isDay ? "sun.max.fill" : "moon.stars.fill", .clear)
            case 1, 2: (name, icon, kind) = (code == 1 ? "Mostly Clear" : "Partly Cloudy", isDay ? "cloud.sun.fill" : "cloud.moon.fill", .cloudy)
            case 3: (name, icon, kind) = ("Overcast", "cloud.fill", .overcast)
            case 45, 48: (name, icon, kind) = ("Fog", "cloud.fog.fill", .fog)
            case 51...57: (name, icon, kind) = ("Drizzle", "cloud.drizzle.fill", .rain)
            case 61...67, 80...82: (name, icon, kind) = (code == 65 || code == 82 ? "Heavy Rain" : "Rain", code == 65 || code == 82 ? "cloud.heavyrain.fill" : "cloud.rain.fill", .rain)
            case 71...77, 85, 86: (name, icon, kind) = ("Snow", "cloud.snow.fill", .snow)
            case 95...99: (name, icon, kind) = ("Thunderstorms", "cloud.bolt.rain.fill", .storm)
            default: (name, icon, kind) = ("Conditions unavailable", "cloud", .unknown)
            }
            self.isDay = isDay
        }
        let isDay: Bool
    }

    struct Hour: Identifiable {
        let id: String
        let time: String
        let temperature: Int
        let conditions: Conditions
        /// Chance of rain or snow, in percent.
        var precipitation: Int? = nil
    }

    struct Day: Identifiable {
        let id: String
        let name: String
        let low: Int
        let high: Int
        let conditions: Conditions
        let precipitation: Int?
    }

    let query: String
    let city: String
    let temperature: Int
    let conditions: Conditions
    let range: String?
    let high: Int?
    let low: Int?
    let uvIndex: Int?
    let wind: Int?
    let hours: [Hour]
    var feelsLike: Int? = nil
    var humidity: Int? = nil
    var days: [Day] = []
    /// The next sunrise or sunset, e.g. ("sunset.fill", "Sunset 4:52 PM").
    var sunEvent: (icon: String, text: String)? = nil
    /// A one-line outlook, such as "Rain likely around 3 PM".
    var outlook: String? = nil
    var unit = "°F"

    init?(query: String, city: String, data: [String:Any]) {
        guard let current = data["current"] as? [String:Any],
              let sample = current["temperature_2m"] as? Double,
              let timestamp = current["time"] as? String,
              let temperature = Self.rounded(sample) else {return nil}
        self.query = query
        self.city = city
        self.temperature = temperature
        if let units = data["current_units"] as? [String:Any],let unit = units["temperature_2m"] as? String {self.unit = unit}
        conditions = Conditions(code:current["weather_code"] as? Int ?? -1,isDay:current["is_day"] as? Int == 1)
        feelsLike = Self.rounded(current["apparent_temperature"] as? Double)
        humidity = Self.rounded(current["relative_humidity_2m"] as? Double)
        let daily = data["daily"] as? [String:Any]
        if let high = Self.rounded((daily?["temperature_2m_max"] as? [Double?])?.first ?? nil),
           let low = Self.rounded((daily?["temperature_2m_min"] as? [Double?])?.first ?? nil) {
            range = "H \(high)°  L \(low)°"
            (self.high,self.low) = (high,low)
        } else {range = nil;(high,low) = (nil,nil)}
        uvIndex = Self.rounded((daily?["uv_index_max"] as? [Double?])?.first ?? nil)
        wind = Self.rounded(current["wind_speed_10m"] as? Double)
        let hourly = data["hourly"] as? [String:Any]
        let times = hourly?["time"] as? [String] ?? []
        let temperatures = hourly?["temperature_2m"] as? [Double?] ?? []
        let codes = hourly?["weather_code"] as? [Int?] ?? []
        let daylight = hourly?["is_day"] as? [Int?] ?? []
        let chances = hourly?["precipitation_probability"] as? [Int?] ?? []
        func value<T>(_ list: [T?],_ index: Int) -> T? { list.indices.contains(index) ? list[index] : nil }
        let upcoming = times.indices.filter {times[$0] > timestamp}
        hours = Array(upcoming.prefix(6)).compactMap { index in
            guard let temperature = Self.rounded(value(temperatures,index)),
                  let hour = Self.hour(times[index]) else {return nil}
            let isDay = value(daylight,index).map {$0 == 1} ?? (6..<18).contains(hour)
            return Hour(id:times[index],time:Self.clock(hour),temperature:temperature,
                        conditions:Conditions(code:value(codes,index) ?? -1,isDay:isDay),precipitation:value(chances,index))
        }
        // The first hour in the next twelve with a good chance of rain or snow.
        if let wet = upcoming.prefix(12).first(where:{(value(chances,$0) ?? 0) >= 50}),let hour = Self.hour(times[wet]) {
            let kind = Conditions(code:value(codes,wet) ?? 61,isDay:true).kind
            let what = kind == .snow ? "Snow" : kind == .storm ? "Storms" : "Rain"
            outlook = wet == upcoming.first ? "\(what) likely in the next hour" : "\(what) likely around \(Self.clock(hour))"
        }
        // Days: today first, then the week ahead.
        let dayTimes = daily?["time"] as? [String] ?? []
        let highs = daily?["temperature_2m_max"] as? [Double?] ?? []
        let lows = daily?["temperature_2m_min"] as? [Double?] ?? []
        let dayCodes = daily?["weather_code"] as? [Int?] ?? []
        let dayChances = daily?["precipitation_probability_max"] as? [Int?] ?? []
        let parse = DateFormatter()
        parse.dateFormat = "yyyy-MM-dd"
        parse.locale = Locale(identifier:"en_US_POSIX")
        let weekday = DateFormatter()
        weekday.setLocalizedDateFormatFromTemplate("EEE")
        days = dayTimes.indices.prefix(6).compactMap { index in
            guard let high = Self.rounded(value(highs,index)),let low = Self.rounded(value(lows,index)) else {return nil}
            let name = index == 0 ? "Today" : parse.date(from:dayTimes[index]).map(weekday.string) ?? dayTimes[index]
            return Day(id:dayTimes[index],name:name,low:low,high:high,
                       conditions:Conditions(code:value(dayCodes,index) ?? -1,isDay:true),precipitation:value(dayChances,index))
        }
        // The next sunrise or sunset after now.
        let sunrises = (daily?["sunrise"] as? [String?] ?? []).compactMap {$0}
        let sunsets = (daily?["sunset"] as? [String?] ?? []).compactMap {$0}
        let events = (sunrises.map {($0,true)} + sunsets.map {($0,false)}).filter {$0.0 > timestamp}.sorted {$0.0 < $1.0}
        if let next = events.first,let hour = Self.hour(next.0),let minute = Int(next.0.suffix(2)) {
            let time = "\(hour % 12 == 0 ? 12 : hour % 12):\(String(format:"%02d",minute)) \(hour < 12 ? "AM" : "PM")"
            sunEvent = next.1 ? ("sunrise.fill","Sunrise \(time)") : ("sunset.fill","Sunset \(time)")
        }
    }

    private static func hour(_ time: String) -> Int? {
        guard let clock = time.split(separator:"T").last,let hour = Int(clock.prefix(2)),(0..<24).contains(hour) else {return nil}
        return hour
    }

    private static func clock(_ hour: Int) -> String { "\(hour % 12 == 0 ? 12 : hour % 12) \(hour < 12 ? "AM" : "PM")" }

    private static func rounded(_ value: Double?) -> Int? {
        guard let value, value.isFinite, abs(value) < 1000 else {return nil}
        return Int(value.rounded())
    }

    /// Sky colors for the open notch behind the weather, darkened so white text stays readable.
    var sky: [Color] {
        let day = conditions.isDay
        switch conditions.kind {
        case .clear: return day ? [Color(red:0.16,green:0.42,blue:0.80),Color(red:0.30,green:0.58,blue:0.90)]
                                : [Color(red:0.04,green:0.07,blue:0.20),Color(red:0.12,green:0.16,blue:0.36)]
        case .cloudy: return day ? [Color(red:0.22,green:0.42,blue:0.68),Color(red:0.42,green:0.55,blue:0.70)]
                                 : [Color(red:0.08,green:0.10,blue:0.22),Color(red:0.20,green:0.23,blue:0.34)]
        case .overcast,.fog: return day ? [Color(red:0.36,green:0.42,blue:0.50),Color(red:0.50,green:0.55,blue:0.60)]
                                        : [Color(red:0.14,green:0.16,blue:0.21),Color(red:0.24,green:0.26,blue:0.30)]
        case .rain: return [Color(red:0.20,green:0.27,blue:0.36),Color(red:0.31,green:0.38,blue:0.46)]
        case .snow: return [Color(red:0.38,green:0.44,blue:0.56),Color(red:0.55,green:0.60,blue:0.70)]
        case .storm: return [Color(red:0.15,green:0.13,blue:0.26),Color(red:0.27,green:0.25,blue:0.38)]
        case .unknown: return [Color(white:0.15),Color(white:0.22)]
        }
    }
}

struct NotchWeatherView: View {
    let forecast: NotchWeather?
    let status: String
    var showPlayer: (() -> Void)?
    let openSettings: () -> Void
    var foreground: Color = .primary
    @AppStorage("weatherDetailed") private var detailed = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            header
            if let forecast {
                stats(forecast)
                if detailed {
                    if !forecast.hours.isEmpty {hourly(forecast)}
                    if forecast.days.count > 1 {daily(forecast)}
                }
            } else if status.isEmpty {
                Button("Set a city in Settings…",action:openSettings).buttonStyle(.link)
            }
            if let showPlayer {
                Button("Now Playing",systemImage:"music.note",action:showPlayer).buttonStyle(.plain)
                    .font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(foreground)
    }

    private var header: some View {
        HStack(alignment:.center,spacing:10) {
            Image(systemName:forecast?.conditions.icon ?? "cloud.fill")
                .weatherSymbol(dark:scheme == .dark)
                .font(.system(size:26))
                .frame(width:34)
            VStack(alignment:.leading,spacing:2) {
                Text(forecast?.city ?? "Weather").font(.system(size:14,weight:.semibold)).lineLimit(1)
                Text(forecast?.outlook ?? forecast?.conditions.name ?? status)
                    .font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength:6)
            if forecast == nil,status.hasPrefix("Checking") {
                ProgressView().controlSize(.small)
            }
            if let forecast {
                VStack(alignment:.trailing,spacing:1) {
                    Text("\(forecast.temperature)°").font(.system(size:28,weight:.light)).monospacedDigit()
                    if let high = forecast.high,let low = forecast.low {
                        Text("H \(high)°  L \(low)°").font(.system(size:10.5,weight:.medium)).foregroundStyle(foreground.opacity(0.7))
                    }
                }
            }
        }
    }

    /// Feels like, chance of rain, wind and the next sunrise or sunset.
    private func stats(_ forecast: NotchWeather) -> some View {
        var items = [(String,String)]()
        if let feels = forecast.feelsLike {items.append(("thermometer.medium","Feels \(feels)°"))}
        if let chance = forecast.days.first?.precipitation ?? forecast.hours.first?.precipitation {items.append(("drop.fill","\(chance)%"))}
        if let wind = forecast.wind {items.append(("wind","\(wind) \(forecast.unit == "°C" ? "km/h" : "mph")"))}
        if let sun = forecast.sunEvent {items.append((sun.icon,sun.text))}
        else if let humidity = forecast.humidity {items.append(("humidity.fill","\(humidity)%"))}
        return HStack(spacing:0) {
            ForEach(Array(items.enumerated()),id:\.offset) { index,item in
                if index > 0 {Spacer(minLength:4)}
                Label(item.1,systemImage:item.0).labelStyle(WeatherStatLabel())
            }
        }
        .font(.system(size:10.5,weight:.medium))
        .foregroundStyle(foreground.opacity(0.78))
        .lineLimit(1)
    }

    private func hourly(_ forecast: NotchWeather) -> some View {
        HStack(spacing:0) {
            column(time:"Now",icon:forecast.conditions.icon,chance:nil,temperature:forecast.temperature)
            ForEach(forecast.hours.prefix(5)) { hour in
                column(time:hour.time,icon:hour.conditions.icon,chance:hour.precipitation,temperature:hour.temperature)
                    .accessibilityLabel("\(hour.time), \(hour.conditions.name), \(hour.temperature) degrees")
            }
        }
        .padding(.vertical,5)
        .background(RoundedRectangle(cornerRadius:12,style:.continuous).fill(foreground.opacity(0.08)))
    }

    private func column(time: String,icon: String,chance: Int?,temperature: Int) -> some View {
        VStack(spacing:3) {
            Text(time).font(.system(size:9.5,weight:.semibold)).foregroundStyle(foreground.opacity(0.7))
            Image(systemName:icon).weatherSymbol(dark:scheme == .dark).font(.system(size:13)).frame(height:16)
            Text(chance.map {$0 >= 20 ? "\($0)%" : " "} ?? " ")
                .font(.system(size:8.5,weight:.bold)).foregroundStyle(Color(red:0.45,green:0.75,blue:1))
                .frame(height:9)
            Text("\(temperature)°").font(.system(size:11,weight:.semibold)).monospacedDigit()
        }
        .frame(maxWidth:.infinity)
    }

    /// The week ahead, each day's low to high drawn on one shared scale, as on iPhone.
    private func daily(_ forecast: NotchWeather) -> some View {
        let days = Array(forecast.days.prefix(5))
        let lowest = days.map(\.low).min() ?? 0, highest = days.map(\.high).max() ?? 1
        let span = CGFloat(max(1,highest - lowest))
        return VStack(spacing:2) {
            ForEach(days) { day in
                HStack(spacing:8) {
                    Text(day.name).font(.system(size:11,weight:.semibold)).frame(width:40,alignment:.leading)
                    Image(systemName:day.conditions.icon).weatherSymbol(dark:scheme == .dark).font(.system(size:11))
                        .frame(width:18)
                    Text(day.precipitation.map {$0 >= 30 ? "\($0)%" : ""} ?? "")
                        .font(.system(size:9,weight:.bold)).foregroundStyle(Color(red:0.45,green:0.75,blue:1))
                        .frame(width:26,alignment:.leading)
                    Text("\(day.low)°").font(.system(size:11,weight:.medium)).foregroundStyle(foreground.opacity(0.6))
                        .monospacedDigit().frame(width:28,alignment:.trailing)
                    GeometryReader { proxy in
                        let start = CGFloat(day.low - lowest) / span * proxy.size.width
                        let end = CGFloat(day.high - lowest) / span * proxy.size.width
                        ZStack(alignment:.leading) {
                            Capsule().fill(foreground.opacity(0.14))
                            Capsule().fill(LinearGradient(colors:[Color(red:0.45,green:0.80,blue:0.95),Color(red:0.98,green:0.78,blue:0.30)],
                                                          startPoint:.leading,endPoint:.trailing))
                                .frame(width:max(5,end - start)).offset(x:start)
                            if day.id == forecast.days.first?.id {
                                Circle().fill(.white).frame(width:5,height:5)
                                    .overlay(Circle().stroke(.black.opacity(0.3),lineWidth:0.5))
                                    .offset(x:min(max(0,CGFloat(forecast.temperature - lowest) / span * proxy.size.width - 2.5),proxy.size.width - 5))
                            }
                        }
                    }
                    .frame(height:5)
                    Text("\(day.high)°").font(.system(size:11,weight:.semibold)).monospacedDigit().frame(width:28,alignment:.trailing)
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("\(day.name), \(day.conditions.name), low \(day.low), high \(day.high) degrees")
            }
        }
    }
}

private extension View {
    /// Full color on a dark background. On a light one the white clouds would vanish, so the
    /// symbols take the text color in layered shades instead.
    @ViewBuilder func weatherSymbol(dark: Bool) -> some View {
        if dark {symbolRenderingMode(.multicolor)} else {symbolRenderingMode(.hierarchical)}
    }
}

private struct WeatherStatLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing:3) {configuration.icon.font(.system(size:9.5));configuration.title}
    }
}

import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// Weather for the notch: location, fetching and refreshing.
extension Desk {
    func showNotchWeather(_ visible: Bool) {showNotchPage(visible ? .weather : .player)}

    func showNotchPage(_ page: NotchPage) {
        guard notchPage != page else {return}
        let animation: Animation? = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeInOut(duration:0.16)
        withAnimation(animation) {notchPage = page}
    }

    /// The pages the open notch can show, in swipe order (Settings can turn weather and the shelf off).
    var notchPages: [NotchPage] {
        let defaults = UserDefaults.standard
        return NotchPage.allCases.filter { page in
            switch page {
            case .player: true
            case .weather: defaults.object(forKey:"notchWeather") as? Bool ?? true
            case .calendar: UpcomingEvents.enabled
            case .shelf: defaults.object(forKey:"notchShelf") as? Bool ?? true
            }
        }
    }

    /// A horizontal swipe over the open notch: the next page, or the previous one.
    func swipeNotchPage(forward: Bool) {
        let pages = notchPages
        guard pages.count > 1 else {return}
        let index = pages.firstIndex(of:notchPage) ?? 0
        showNotchPage(pages[(index + (forward ? 1 : pages.count - 1)) % pages.count])
    }

    /// Automatic (the default) finds the Mac's location; City uses the city typed in Settings.
    var weatherFollowsLocation: Bool {
        (UserDefaults.standard.string(forKey:"weatherLocationMode") ?? "Automatic") == "Automatic"
    }

    /// Switches to Automatic and looks up the location now.
    func requestWeatherLocation() {
        UserDefaults.standard.set("Automatic",forKey:"weatherLocationMode")
        refreshWeatherLocation(force:true)
    }

    /// Settings → Weather → Use Precise Location: the only place Overhead asks for Location Services.
    func usePreciseWeatherLocation() {
        UserDefaults.standard.set("Automatic",forKey:"weatherLocationMode")
        refreshWeatherLocation(force:true,precise:true)
    }

    /// Finds where the Mac is: Location Services if it's allowed (Overhead only asks for it from
    /// Use Precise Location, so a new install asks for nothing), else an approximate location from
    /// the internet connection (ipapi.co, then ipwho.is), then the saved city. The last place
    /// found is remembered (rounded to about 1 km) so weather shows straight away at launch.
    func refreshWeatherLocation(force: Bool = false,precise: Bool = false) {
        guard weatherFollowsLocation,!locatingWeather else {return}
        let defaults = UserDefaults.standard
        if weatherLocationCoordinates == nil,let latitude = defaults.object(forKey:"autoWeatherLatitude") as? Double,
           let longitude = defaults.object(forKey:"autoWeatherLongitude") as? Double {
            weatherLocationCoordinates = CLLocationCoordinate2D(latitude:latitude,longitude:longitude)
            weatherPlaceName = defaults.string(forKey:"autoWeatherName")
            weatherLocationSource = defaults.string(forKey:"autoWeatherSource") ?? ""
            nearbyWeather = true
            updateWeather()
        }
        locatingWeather = true
        weatherLocation.onLateAuthorization = { [weak self] in self?.refreshWeatherLocation() }
        let located: (CLLocationCoordinate2D?) -> Void = { [weak self] coordinates in
            guard let self else {return}
            Task { @MainActor in
                if let coordinates {
                    let place = try? await CLGeocoder().reverseGeocodeLocation(
                        CLLocation(latitude:coordinates.latitude,longitude:coordinates.longitude)).first
                    self.useWeatherLocation(coordinates,name:place?.locality ?? place?.name,source:"Location Services")
                } else if let approximate = await approximateLocation() {
                    self.useWeatherLocation(approximate.coordinates,name:approximate.name,source:"Approximate, from your internet connection")
                } else {
                    self.locatingWeather = false
                    if self.weatherLocationCoordinates == nil {
                        self.weatherLocationSource = "Location unavailable; using your city"
                        self.updateWeather()
                    }
                    if force {self.message = "Location unavailable. Check Location Services or your connection."}
                }
            }
        }
        if precise || weatherLocation.authorized {weatherLocation.request(located)} else {located(nil)}
    }

    private func useWeatherLocation(_ coordinates: CLLocationCoordinate2D,name: String?,source: String) {
        locatingWeather = false
        guard weatherFollowsLocation else {return}
        let rounded = CLLocationCoordinate2D(latitude:(coordinates.latitude*100).rounded()/100,
                                             longitude:(coordinates.longitude*100).rounded()/100)
        weatherLocationCoordinates = rounded
        weatherPlaceName = name
        weatherLocationSource = source
        nearbyWeather = true
        let defaults = UserDefaults.standard
        defaults.set(rounded.latitude,forKey:"autoWeatherLatitude")
        defaults.set(rounded.longitude,forKey:"autoWeatherLongitude")
        defaults.set(name,forKey:"autoWeatherName")
        defaults.set(source,forKey:"autoWeatherSource")
        updateWeather()
    }

    func fetchWeather() {
        if locatingWeather {weatherLocation.cancel(); locatingWeather = false}
        UserDefaults.standard.set("City",forKey:"weatherLocationMode")
        weatherLocationCoordinates = nil
        weatherPlaceName = nil
        weatherLocationSource = ""
        nearbyWeather = false
        UserDefaults.standard.set(city.trimmingCharacters(in:.whitespacesAndNewlines),forKey:"city")
        updateWeather()
    }

    /// Settings → Weather → Temperature: Automatic follows the Mac's region.
    var weatherUsesCelsius: Bool {
        switch UserDefaults.standard.string(forKey:"weatherUnit") ?? "Automatic" {
        case "Celsius": true
        case "Fahrenheit": false
        default: Locale.current.measurementSystem != .us
        }
    }

    /// What the notch asks Open-Meteo for: now, the next hours, and the week.
    nonisolated static func forecastParameters(latitude: Double,longitude: Double,celsius: Bool) -> [String:String] {
        ["latitude":String(latitude),"longitude":String(longitude),"timezone":"auto",
         "temperature_unit":celsius ? "celsius" : "fahrenheit","wind_speed_unit":celsius ? "kmh" : "mph","forecast_days":"6",
         "current":"temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,is_day,wind_speed_10m",
         "hourly":"temperature_2m,weather_code,is_day,precipitation_probability",
         "daily":"temperature_2m_max,temperature_2m_min,uv_index_max,weather_code,sunrise,sunset,precipitation_probability_max"]
    }

    func updateWeather() {
        let id = UUID(); weatherID = id; lastWeather = Date()
        let coordinates = weatherLocationCoordinates
        let query = coordinates == nil ? city.trimmingCharacters(in:.whitespacesAndNewlines) : "Current location"
        if forecast?.query != query {forecast = nil}
        guard !query.isEmpty else {weather = "";return}
        if forecast == nil {weather = "Checking weather…"}
        Task { @MainActor in
            do {
                let location: (latitude: Double, longitude: Double, name: String)
                if let coordinates {
                    location = ((coordinates.latitude*100).rounded()/100,(coordinates.longitude*100).rounded()/100,
                                self.weatherPlaceName ?? query)
                } else {
                    let places = try await json("https://geocoding-api.open-meteo.com/v1/search",["name":query,"count":"1"])
                    guard let place = (places["results"] as? [[String:Any]])?.first,
                          let lat = place["latitude"] as? Double, let lon = place["longitude"] as? Double else {throw URLError(.resourceUnavailable)}
                    location = (lat,lon,place["name"] as? String ?? query)
                }
                let celsius = weatherUsesCelsius
                let data = try await json("https://api.open-meteo.com/v1/forecast",Self.forecastParameters(
                    latitude:location.latitude,longitude:location.longitude,celsius:celsius))
                guard let forecast = NotchWeather(query:query,city:location.name,data:data)
                else {throw URLError(.cannotParseResponse)}
                guard self.weatherID == id else {return}
                self.forecast = forecast
                self.weather = "\(forecast.city) · \(forecast.temperature)\(forecast.unit)"
            } catch {
                if self.weatherID == id {
                    self.forecast = nil
                    self.weather = "Weather unavailable for \(query)"
                }
            }
        }
    }
}

/// An approximate location from the internet connection, for when Location Services is off or
/// declined. Asks ipapi.co, then ipwho.is; neither needs an account.
func approximateLocation() async -> (coordinates: CLLocationCoordinate2D,name: String?)? {
    for url in ["https://ipapi.co/json/","https://ipwho.is/"] {
        guard let result = try? await json(url,[:]) else {continue}
        let latitude = (result["latitude"] as? Double) ?? Double(result["latitude"] as? String ?? "")
        let longitude = (result["longitude"] as? Double) ?? Double(result["longitude"] as? String ?? "")
        guard let latitude,let longitude,(-90...90).contains(latitude),(-180...180).contains(longitude),
              latitude != 0 || longitude != 0 else {continue}
        return (CLLocationCoordinate2D(latitude:latitude,longitude:longitude),result["city"] as? String)
    }
    return nil
}

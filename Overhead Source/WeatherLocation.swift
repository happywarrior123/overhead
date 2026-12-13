import CoreLocation

final class WeatherLocation: NSObject, CLLocationManagerDelegate {
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return manager
    }()
    private var completion: ((CLLocationCoordinate2D?) -> Void)?
    private var timeout: DispatchWorkItem?
    /// Called when access is granted after a request already gave up (the prompt was answered late).
    var onLateAuthorization: (() -> Void)?
    private var requestedLocation = false

    /// Whether Location Services is allowed. Checking doesn't ask.
    var authorized: Bool { manager.authorizationStatus == .authorizedAlways }

    func request(_ completion: @escaping (CLLocationCoordinate2D?) -> Void) {
        cancel()
        self.completion = completion
        let timeout = DispatchWorkItem { [weak self] in self?.finish(nil) }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+30,execute:timeout)
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: beginLocationRequest()
        default: finish(nil)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else {
            if manager.authorizationStatus == .authorizedAlways {onLateAuthorization?()}
            return
        }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: beginLocationRequest()
        case .denied, .restricted: finish(nil)
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager,didUpdateLocations locations: [CLLocation]) {
        let location = locations.last {
            $0.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid($0.coordinate) &&
                abs($0.timestamp.timeIntervalSinceNow) < 300
        }
        finish(location?.coordinate)
    }

    func locationManager(_ manager: CLLocationManager,didFailWithError error: Error) {
        finish(nil)
    }

    func cancel() {
        completion = nil
        timeout?.cancel()
        timeout = nil
        if requestedLocation {manager.stopUpdatingLocation()}
        requestedLocation = false
    }

    private func finish(_ coordinates: CLLocationCoordinate2D?) {
        let reply = completion
        cancel()
        reply?(coordinates)
    }

    private func beginLocationRequest() {
        guard !requestedLocation else {return}
        requestedLocation = true
        manager.requestLocation()
    }
}

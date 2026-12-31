import CoreLocation
import Foundation

/// Local weather for the wallpaper. Your position is rounded to about 10 km before it is sent to
/// open-meteo.com, and is never logged or passed to the Car Thing.
final class Weather: NSObject, CLLocationManagerDelegate {
    struct Now: Equatable { var scene: String, words: String }
    private(set) var now: Now?
    var onChange: (() -> Void)?
    private lazy var manager = CLLocationManager()
    private var place: (Double, Double)?
    /// While true, macOS's question about your location waits for `ask`.
    var hold = false
    var permission: CLAuthorizationStatus { manager.authorizationStatus }
    func ask() { manager.requestWhenInUseAuthorization() }

    static func sky(_ code: Int) -> (String, String) {
        switch code {
        case 0, 1: ("clear", "Clear")
        case 2: ("partly", "Partly cloudy")
        case 45, 48: ("fog", "Fog")
        case 51...67, 80...82: ("rain", "Rain")
        case 71...77, 85, 86: ("snow", "Snow")
        case 95...99: ("storm", "Thunderstorm")
        default: ("cloudy", "Cloudy")
        }
    }

    static func parse(_ d: Data) -> Now? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let c = j["current"] as? [String: Any],
              let t = c["temperature_2m"] as? Double, let code = c["weather_code"] as? Int, let day = c["is_day"] as? Int else { return nil }
        let (scene, name) = sky(code)
        return Now(scene: scene + (day == 1 ? "-day" : "-night"), words: "\(Int(t.rounded()))° \(name)")
    }

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        log("location: permission \(manager.authorizationStatus.rawValue) (0 not asked, 2 denied, 3 allowed)")
        if manager.authorizationStatus == .notDetermined, !hold { manager.requestWhenInUseAuthorization() }
        Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let s = manager.authorizationStatus
        if s == .authorizedAlways || s == .authorized { manager.requestLocation() }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        log("location permission: \(m.authorizationStatus.rawValue) (3 is allowed, 0 is not asked, 2 is denied)")
        if m.authorizationStatus == .notDetermined { if !hold { m.requestWhenInUseAuthorization() } } else { refresh() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let c = l.last?.coordinate else { return }
        place = ((c.latitude * 10).rounded() / 10, (c.longitude * 10).rounded() / 10)
        fetch()
    }

    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        log("location: \(e.localizedDescription)")
        if place != nil { fetch() }
    }

    private func fetch() {
        guard let (lat, lon) = place else { return }
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [URLQueryItem(name: "latitude", value: String(format: "%.1f", lat)), URLQueryItem(name: "longitude", value: String(format: "%.1f", lon)),
                        URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                        URLQueryItem(name: "temperature_unit", value: Locale.current.measurementSystem == .us ? "fahrenheit" : "celsius")]
        URLSession.shared.dataTask(with: u.url!) { [weak self] d, _, e in
            let n = d.flatMap(Self.parse)
            DispatchQueue.main.async {
                guard let self else { return }
                guard let n else { return log("weather: \(e?.localizedDescription ?? "unexpected answer")") }
                if n != self.now { self.now = n; log("weather: \(n.words) (\(n.scene))"); self.onChange?() }
            }
        }.resume()
    }
}

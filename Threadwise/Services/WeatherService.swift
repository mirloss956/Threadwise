import CoreLocation
import Foundation

struct DayWeather: Equatable {
    var tempMax: Double
    var tempMin: Double
    var code: Int
    /// 反向地理編碼出的城市／區名；定位失敗改用預設地點時為 nil
    var locationName: String? = nil
    /// 定位失敗，使用預設地點（台北）
    var isDefaultLocation = false
}

enum WeatherError: LocalizedError {
    case unavailable

    var errorDescription: String? { String(localized: "目前取不到氣溫，請手動輸入。") }
}

/// 以 Open-Meteo（免金鑰）取得某天氣溫；位置用 CoreLocation，拒絕授權時改用台北
@MainActor
final class WeatherService: NSObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<(CLLocationCoordinate2D, Bool), Never>?
    private let fallback = CLLocationCoordinate2D(latitude: 25.033, longitude: 121.565)

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func weather(on date: Date) async throws -> DayWeather {
        let (coordinate, isDefault) = await currentCoordinate()
        let locationName = isDefault ? nil : await Self.placeName(for: coordinate)
        let day = Self.formatter.string(from: date)
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", coordinate.latitude)),
            .init(name: "longitude", value: String(format: "%.3f", coordinate.longitude)),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
            .init(name: "timezone", value: "auto"),
            .init(name: "start_date", value: day),
            .init(name: "end_date", value: day),
        ]
        guard let url = components.url else { throw WeatherError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw WeatherError.unavailable }
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            guard let high = decoded.daily.temperature_2m_max.first.flatMap({ $0 }),
                  let low = decoded.daily.temperature_2m_min.first.flatMap({ $0 }) else {
                throw WeatherError.unavailable
            }
            return DayWeather(tempMax: high, tempMin: low, code: decoded.daily.weather_code.first.flatMap { $0 } ?? 0,
                              locationName: locationName, isDefaultLocation: isDefault)
        } catch {
            throw WeatherError.unavailable
        }
    }

    /// 回傳座標與是否為預設地點（台北）
    private func currentCoordinate() async -> (CLLocationCoordinate2D, Bool) {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return (fallback, true)
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        guard continuation == nil else { return (fallback, true) }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.requestLocation()
            // 最多等 8 秒，避免模擬器沒有位置時卡住
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                self?.finish(self?.fallback)
            }
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        guard let continuation else { return }
        self.continuation = nil
        if let coordinate {
            continuation.resume(returning: (coordinate, false))
        } else {
            continuation.resume(returning: (fallback, true))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        Task { @MainActor in self.finish(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            Task { @MainActor in self.finish(nil) }
        default:
            break
        }
    }

    /// 反向地理編碼成「城市 區」；失敗時回傳 nil
    private static func placeName(for coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let city = mark.locality ?? mark.administrativeArea
        var parts: [String] = []
        if let city { parts.append(city) }
        if let district = mark.subLocality, district != city { parts.append(district) }
        if parts.isEmpty, let name = mark.name { parts.append(name) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private struct Response: Decodable {
        struct Daily: Decodable {
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let weather_code: [Int?]
        }
        let daily: Daily
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

enum WeatherSymbol {
    /// WMO weather code → SF Symbol
    static func name(for code: Int?) -> String {
        switch code ?? -1 {
        case 0: "sun.max"
        case 1, 2: "cloud.sun"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51...57, 61...67, 80...82: "cloud.rain"
        case 71...77, 85, 86: "cloud.snow"
        case 95...99: "cloud.bolt.rain"
        default: "thermometer.medium"
        }
    }

    /// WMO weather code → 給 AI 看的天氣描述
    static func description(for code: Int?) -> String {
        switch code ?? -1 {
        case 0: "晴天"
        case 1, 2: "晴時多雲"
        case 3: "陰天"
        case 45, 48: "有霧"
        case 51...57: "毛毛雨"
        case 61...67, 80...82: "下雨"
        case 71...77, 85, 86: "下雪"
        case 95...99: "雷雨"
        default: "天氣不明"
        }
    }
}

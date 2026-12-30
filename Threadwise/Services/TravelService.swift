import Foundation

struct GeocodedPlace: Identifiable, Hashable {
    var id: Int
    var name: String
    var admin1: String?
    var country: String?
    var latitude: Double
    var longitude: Double

    /// 「城市, 省／州, 國家」，重複的部分只留一次
    var displayName: String {
        var parts = [name]
        for part in [admin1, country] {
            if let part, !part.isEmpty, !parts.contains(part) { parts.append(part) }
        }
        return parts.joined(separator: ", ")
    }
}

struct TravelWeather {
    var days: [TravelDayWeather]
    var note: String?
}

enum TravelServiceError: LocalizedError {
    case searchFailed, weatherUnavailable

    var errorDescription: String? {
        switch self {
        case .searchFailed: String(localized: "搜尋地點失敗，請檢查網路後重試。")
        case .weatherUnavailable: String(localized: "目前取不到目的地的天氣，請稍後重試。")
        }
    }
}

/// 以 Open-Meteo（免金鑰）搜尋地名並取得旅行期間每日天氣
enum TravelService {
    /// 預報最多約 16 天；保守取 14 天，避免時區差一天而被拒絕
    static let forecastHorizonDays = 14

    // MARK: - 地理編碼

    static func searchPlaces(_ query: String) async throws -> [GeocodedPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        let language = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? "en" : "zh"
        components.queryItems = [
            .init(name: "name", value: String(trimmed.prefix(80))),
            .init(name: "count", value: "6"),
            .init(name: "language", value: language),
            .init(name: "format", value: "json"),
        ]
        guard let url = components.url else { throw TravelServiceError.searchFailed }
        struct Response: Decodable {
            struct Place: Decodable {
                let id: Int
                let name: String
                let latitude: Double
                let longitude: Double
                let admin1: String?
                let country: String?
            }
            let results: [Place]?
        }
        do {
            let response: Response = try await fetch(url)
            return (response.results ?? []).map {
                GeocodedPlace(id: $0.id, name: $0.name, admin1: $0.admin1, country: $0.country,
                              latitude: $0.latitude, longitude: $0.longitude)
            }
        } catch {
            throw TravelServiceError.searchFailed
        }
    }

    // MARK: - 天氣

    /// 預報範圍內用預報；超出範圍（或預報缺資料）的日子改用去年同期的實際天氣，並標示為估計
    static func weather(
        latitude: Double, longitude: Double, from start: Date, to end: Date, now: Date = .now
    ) async throws -> TravelWeather {
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        guard startDay <= endDay,
              let limit = calendar.date(byAdding: .day, value: forecastHorizonDays, to: calendar.startOfDay(for: now)) else {
            throw TravelServiceError.weatherUnavailable
        }
        var dates: [Date] = []
        var cursor = startDay
        while cursor <= endDay, dates.count < 60 {
            dates.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        var forecast: [String: DayValue] = [:]
        if startDay <= limit {
            forecast = (try? await daily(
                host: "api.open-meteo.com/v1/forecast", latitude: latitude, longitude: longitude,
                from: startDay, to: min(endDay, limit)
            )) ?? [:]
        }

        let missing = dates.filter { forecast[key($0)] == nil }
        var archive: [String: DayValue] = [:]
        if let first = missing.first, let last = missing.last,
           let priorFirst = calendar.date(byAdding: .year, value: -1, to: first),
           let priorLast = calendar.date(byAdding: .year, value: -1, to: last) {
            archive = (try? await daily(
                host: "archive-api.open-meteo.com/v1/archive", latitude: latitude, longitude: longitude,
                from: priorFirst, to: priorLast
            )) ?? [:]
        }

        var days: [TravelDayWeather] = []
        for date in dates {
            if let value = forecast[key(date)] {
                days.append(TravelDayWeather(date: date, tempMax: value.max, tempMin: value.min, code: value.code, isEstimate: false))
            } else if let prior = calendar.date(byAdding: .year, value: -1, to: date), let value = archive[key(prior)] {
                days.append(TravelDayWeather(date: date, tempMax: value.max, tempMin: value.min, code: value.code, isEstimate: true))
            }
        }
        guard !days.isEmpty else { throw TravelServiceError.weatherUnavailable }

        var notes: [String] = []
        let estimated = days.filter(\.isEstimate).count
        if estimated == days.count {
            notes.append(String(localized: "旅行日期超出預報範圍（約 2 週內），以下氣溫與天氣取自去年同期，僅供參考。"))
        } else if estimated > 0 {
            notes.append(String(localized: "部分日期超出預報範圍，標示「估計」的日子取自去年同期的天氣，僅供參考。"))
        }
        if days.count < dates.count {
            notes.append(String(localized: "部分日期取不到天氣資料。"))
        }
        return TravelWeather(days: days, note: notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }

    private struct DayValue {
        var max: Double
        var min: Double
        var code: Int
    }

    private static func daily(
        host: String, latitude: Double, longitude: Double, from: Date, to: Date
    ) async throws -> [String: DayValue] {
        var components = URLComponents(string: "https://\(host)")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", latitude)),
            .init(name: "longitude", value: String(format: "%.3f", longitude)),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
            .init(name: "timezone", value: "auto"),
            .init(name: "start_date", value: key(from)),
            .init(name: "end_date", value: key(to)),
        ]
        guard let url = components.url else { throw TravelServiceError.weatherUnavailable }
        struct Response: Decodable {
            struct Daily: Decodable {
                let time: [String]
                let temperature_2m_max: [Double?]
                let temperature_2m_min: [Double?]
                let weather_code: [Int?]
            }
            let daily: Daily
        }
        let response: Response = try await fetch(url)
        let daily = response.daily
        var result: [String: DayValue] = [:]
        for (index, day) in daily.time.enumerated() {
            guard index < daily.temperature_2m_max.count, index < daily.temperature_2m_min.count,
                  let high = daily.temperature_2m_max[index], let low = daily.temperature_2m_min[index] else { continue }
            let code = index < daily.weather_code.count ? (daily.weather_code[index] ?? 0) : 0
            result[day] = DayValue(max: high, min: low, code: code)
        }
        return result
    }

    private static func fetch<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func key(_ date: Date) -> String { formatter.string(from: date) }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

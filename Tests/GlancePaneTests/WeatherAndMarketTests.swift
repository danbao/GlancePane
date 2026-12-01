import Foundation
func weatherAndMarketTestCases() -> [TestCase] {
    [
        TestCase("stock cache filters symbols") {
            try testStockCacheFiltersSymbols()
        },
        TestCase("stock fetch skips empty symbols") {
            try await testStockFetchSkipsEmptySymbols()
        },
        TestCase("weather cache reads cached snapshot") {
            try testWeatherCacheReadsCachedSnapshot()
        },
        TestCase("legacy weather cache remains readable") {
            try testLegacyWeatherCacheRemainsReadable()
        },
        TestCase("weather fetch reports missing setup") {
            try await testWeatherFetchReportsMissingSetup()
        },
        TestCase("weather fetch keeps partial cached data") {
            try await testWeatherFetchKeepsPartialCachedData()
        },
        TestCase("weather complete failure preserves cache freshness") {
            try await testWeatherCompleteFailurePreservesFreshness()
        },
        TestCase("weather valid no-data clears a precipitation-only cache") {
            try await testWeatherNoDataClearsPrecipitationCache()
        },
        TestCase("weather config changes reject unrelated cache before and after failure") {
            try await testWeatherConfigChangesRejectCache()
        },
        TestCase("weather resumes after hiding an in-flight request") {
            try await testWeatherResumesAfterHidingRequest()
        },
        TestCase("obsolete weather completion cannot replace a newer request") {
            try await testObsoleteWeatherCompletion()
        },
        TestCase("weather restart protects live and cached data from late completion") {
            try await testWeatherRestartProtectsCache()
        },
        TestCase("weather icons map common conditions") {
            try testWeatherIconsMapCommonConditions()
        },
        TestCase("WMO weather codes map to symbols") {
            try testWmoWeatherCodesMapToSymbols()
        },
        TestCase("open-meteo forecast maps to snapshot") {
            try await testOpenMeteoForecastMapsToSnapshot()
        },
        TestCase("open-meteo handles sparse arrays and local time") {
            try await testOpenMeteoHandlesSparseArraysAndLocalTime()
        },
        TestCase("open-meteo needs only location") {
            try await testOpenMeteoNeedsOnlyLocation()
        },
        TestCase("open-meteo partial keeps cached air quality") {
            try await testOpenMeteoPartialKeepsCachedAirQuality()
        },
        TestCase("open-meteo rejects incompatible cached air quality") {
            try await testOpenMeteoRejectsIncompatibleCachedAirQuality()
        },
        TestCase("open-meteo rejects cached air quality from another location") {
            try await testOpenMeteoRejectsCachedAirQualityFromAnotherLocation()
        },
        TestCase("open-meteo changed name invalidates cached coordinates") {
            try await testOpenMeteoChangedNameInvalidatesCachedCoordinates()
        },
        TestCase("open-meteo geocoding separates names and coordinates") {
            try await testOpenMeteoGeocodingSeparatesNamesAndCoordinates()
        },
        TestCase("qweather daily and air quality fetch") {
            try await testQWeatherDailyAndAirQualityFetch()
        },
        TestCase("qweather air quality uses path params") {
            try await testQWeatherAirQualityUsesPathParams()
        },
        TestCase("qweather rejects open-meteo cache") {
            try await testQWeatherRejectsOpenMeteoCache()
        },
        TestCase("AQI value and color mapping") {
            try testAqiValueAndColorMapping()
        },
        TestCase("stock fetch preserves per-symbol cache") {
            try await testStockFetchPreservesPerSymbolCache()
        },
        TestCase("config reload ignores stale stock response") {
            try await testConfigReloadIgnoresStaleStockResponse()
        },
        TestCase("weather endpoints fetch concurrently and cache date formatters") {
            try await testWeatherConcurrentEndpointsAndFormatterCache()
        },
        TestCase("weather wind direction handles negative and non-finite angles") {
            try testWeatherWindDirectionBounds()
        },
        TestCase("weather dominant pollutant scales concentrations against reference thresholds") {
            try testWeatherDominantPollutantNormalization()
        },
        TestCase("qweather rejects insecure HTTP apiHost and parses PKCS8 v2 keys") {
            try await testQWeatherHTTPSAndPKCS8V2Parsing()
        },
        TestCase("qweather air quality tolerates duplicate pollutant codes") {
            try await testQWeatherDuplicatePollutantCodes()
        },
        TestCase("stock cache handles duplicate symbols and preserves configured order") {
            try testStockCacheDuplicateAndOrdering()
        },
        TestCase("numeric formatters handle negative prices and non-finite inputs safely") {
            try testNumericFormatterSafety()
        },
        TestCase("issue 33: canceled market refresh cannot overwrite newer cache") {
            try await testCanceledMarketRefreshCannotOverwriteNewerCache()
        }
    ]
}

private func testStockCacheFiltersSymbols() throws {
    let directory = try makeTestDirectory("stock-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let snapshot = StockSnapshot(
        quotes: [
            makeQuote(symbol: "AAPL", name: "Apple"),
            makeQuote(symbol: "MSFT", name: "Microsoft")
        ],
        fetchedAt: Date(timeIntervalSince1970: 100)
    )
    try writeJSON(snapshot, to: store.stockCacheURL)

    let service = StockService(cacheURL: store.stockCacheURL)
    let quotes = service.loadCached(symbols: ["MSFT", "TSLA"])

    try expectEqual(quotes.map(\.symbol), ["MSFT"])
    try expectEqual(quotes.first?.isCached, true)
}

private func testStockFetchSkipsEmptySymbols() async throws {
    let directory = try makeTestDirectory("empty-stock-fetch")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = StockService(cacheURL: store.stockCacheURL)

    let result = await service.fetch(symbols: [" ", ""])

    switch result {
    case .success(let quotes):
        try expectEqual(quotes, [])
    case .failure(let error):
        throw TestFailure(message: "expected success for empty symbols, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherCacheReadsCachedSnapshot() throws {
    let directory = try makeTestDirectory("weather-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let snapshot = makeWeatherSnapshot()
    try writeJSON(snapshot, to: store.weatherCacheURL)

    let service = WeatherService(cacheURL: store.weatherCacheURL)
    let cached = service.loadCached(config: matchingWeatherConfig(snapshot))

    try expectEqual(cached?.isCached, true)
    try expectEqual(cached?.locationName, "Sample District")
    try expectEqual(cached?.current?.condition, "多云")
}

private func testLegacyWeatherCacheRemainsReadable() throws {
    let directory = try makeTestDirectory("legacy-weather-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let encoded = try JSONEncoder().encode(makeWeatherSnapshot())
    guard var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        throw TestFailure(message: "expected encoded weather object", file: #fileID, line: #line)
    }
    object.removeValue(forKey: "daily")
    object.removeValue(forKey: "airQuality")
    object.removeValue(forKey: "timeZoneIdentifier")
    let legacyData = try JSONSerialization.data(withJSONObject: object)
    try legacyData.write(to: store.weatherCacheURL, options: [.atomic])

    let cached = WeatherService(cacheURL: store.weatherCacheURL).loadCached(config: matchingWeatherConfig(makeWeatherSnapshot()))

    try expectEqual(cached?.isCached, true)
    try expectEqual(cached?.daily, [])
    try expectEqual(cached?.airQuality, nil)
    try expectEqual(cached?.timeZoneIdentifier, nil)
    try expectEqual(cached?.current?.condition, "多云")
}

private func testWeatherFetchReportsMissingSetup() async throws {
    let directory = try makeTestDirectory("weather-setup")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = WeatherService(cacheURL: store.weatherCacheURL)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "Sample District", longitude: 120, latitude: 30)
    config.weather.qweather.apiHost = ""

    let result = await service.fetch(config: config)

    switch result {
    case .failure(.setupRequired(let message)):
        try expect(message.contains("apiHost"), "setup message should mention apiHost")
    case .success:
        throw TestFailure(message: "expected setupRequired failure", file: #fileID, line: #line)
    case .failure(let error):
        throw TestFailure(message: "expected setupRequired failure, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherFetchKeepsPartialCachedData() async throws {
    let directory = try makeTestDirectory("weather-partial")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(makeWeatherSnapshot(), to: store.weatherCacheURL)

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            throw URLError(.timedOut)
        case "/v7/weather/24h":
            return try httpResponse(
                for: request,
                json: """
                {
                  "code": "200",
                  "hourly": [
                    {
                      "fxTime": "2026-07-10T10:00+08:00",
                      "temp": "31",
                      "text": "晴",
                      "icon": "100",
                      "pop": "0",
                      "precip": "0.0"
                    }
                  ],
                  "fxLink": "https://www.qweather.com"
                }
                """
            )
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            throw URLError(.badURL)
        }
    }

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "Sample District", longitude: 120, latitude: 30)
    config.weather.qweather.apiHost = "https://example.test"
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.condition, "多云")
        try expectEqual(snapshot.hourly.first?.condition, "晴")
        try expect(snapshot.errorMessage != nil, "partial snapshot should retain the request error")
    case .failure(let error):
        throw TestFailure(message: "expected partial weather success, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherCompleteFailurePreservesFreshness() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    for provider in [WeatherProvider.openMeteo, .qweather] {
        let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-all-failed"))
        let original = makeCachedWeather(provider: provider)
        try writeJSON(original, to: store.weatherCacheURL)
        var config = AppConfig.default
        config.weather.provider = provider
        config.weather.location = WeatherLocationConfig(name: "", longitude: original.longitude, latitude: original.latitude)
        config.weather.qweather.apiHost = "example.test"
        let service = WeatherService(
            cacheURL: store.weatherCacheURL,
            client: MockHTTPClient { _ in throw URLError(.timedOut) },
            now: { Date(timeIntervalSince1970: 2_000) }
        )
        let result = await service.fetch(config: config)
        guard case .failure(.usingCache(let cached, _)) = result else {
            throw TestFailure(message: "complete failure must report cached data for \(provider)", file: #fileID, line: #line)
        }
        try expectEqual(cached.updatedAt, original.updatedAt)
        try expect(cached.isCached, "complete failure must keep the cache identity")
        try expectEqual(service.loadCached(config: config.weather)?.updatedAt, original.updatedAt)
    }
}

private func testWeatherNoDataClearsPrecipitationCache() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-no-data"))
    let base = makeWeatherSnapshot()
    let original = WeatherSnapshot(
        provider: .qweather, locationName: "Configured Location", locationID: nil,
        longitude: 13.4, latitude: 52.5, timeZoneIdentifier: nil,
        current: nil, hourly: [], daily: [], minutely: base.minutely,
        precipitationSummary: "Old rain", airQuality: nil, attributionURL: nil,
        updatedAt: Date(timeIntervalSince1970: 1_000), isCached: false, errorMessage: nil
    )
    try expect(!original.minutely.isEmpty, "fixture must contain old precipitation")
    try writeJSON(original, to: store.weatherCacheURL)
    var config = AppConfig.default
    config.weather = matchingWeatherConfig(original)
    config.weather.qweather.apiHost = "example.test"
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: MockHTTPClient { request in
        if request.url?.path == "/v7/minutely/5m" {
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        }
        throw URLError(.timedOut)
    })
    guard case .success(let snapshot) = await service.fetch(config: config) else {
        throw TestFailure(message: "valid no-data must clear old rain instead of restoring it", file: #fileID, line: #line)
    }
    try expect(snapshot.minutely.isEmpty, "old precipitation must be cleared")
    try expectEqual(service.loadCached(config: config.weather)?.minutely, [])
}

@MainActor
private func testWeatherConfigChangesRejectCache() async throws {
    for changesProvider in [false, true] {
        let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-config-cache"))
        try writeJSON(makeCachedWeather(), to: store.weatherCacheURL)
        let client = MockHTTPClient { _ in throw URLError(.timedOut) }
        let model = makeWeatherTestModel(store: store, client: client)
        defer { model.stop() }
        try expect(model.weatherSnapshot.current != nil, "matching cache should appear immediately")
        var config = model.config
        if changesProvider {
            config.weather.provider = .qweather
        } else {
            config.weather.location.longitude = -74
            config.weather.location.latitude = 40.7
        }
        model.apply(config: config)
        try expectEqual(model.weatherSnapshot.current, nil)
        try await eventually { model.weatherStatus == .offline || model.weatherStatus == .setup }
        try expectEqual(model.weatherSnapshot.current, nil)
        let restarted = DashboardModel(
            config: config, configStore: store, displayManager: DisplayManager(),
            weatherService: WeatherService(cacheURL: store.weatherCacheURL, client: client)
        )
        try expectEqual(restarted.weatherSnapshot.current, nil)
    }
}

@MainActor
private func testWeatherResumesAfterHidingRequest() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-resume"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 1 }
    model.setPage(.weather, enabled: false)
    await client.completeForecast(1, temperature: 10)
    // Let the already-started request finish while the page is hidden.
    try await Task.sleep(nanoseconds: 50_000_000)
    try expectEqual(model.weatherStatus, .hidden)
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
}

@MainActor
private func testObsoleteWeatherCompletion() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-obsolete"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 1 }
    model.setPage(.weather, enabled: false)
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(1, temperature: 10)
    try await Task.sleep(nanoseconds: 50_000_000)
    model.showPage(.weather)
    try expectEqual(model.weatherSnapshot.current, nil)
    let count = await client.forecastCount
    try expectEqual(count, 2)
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
}

@MainActor
private func testWeatherRestartProtectsCache() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-restart"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.start()
    try await eventually { await client.forecastCount == 1 }
    model.stop()
    model.start()
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    await client.completeForecast(1, temperature: 10)
    try await Task.sleep(nanoseconds: 50_000_000)
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
    let cached = WeatherService(cacheURL: store.weatherCacheURL).loadCached(config: model.config.weather)
    try expectEqual(cached?.current?.temperatureCelsius, 20)
}

private func testWeatherIconsMapCommonConditions() throws {
    try expectEqual(WeatherIconMapper.symbolName(for: "100", condition: nil), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "150", condition: nil), "moon.stars.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "104", condition: nil), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "301", condition: nil), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "308", condition: nil), "cloud.heavyrain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "302", condition: nil), "cloud.bolt.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "400", condition: nil), "cloud.snow.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "500", condition: nil), "cloud.fog.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "503", condition: nil), "wind")
    try expectEqual(WeatherIconMapper.symbolName(for: "900", condition: nil), "thermometer.sun.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "雷阵雨"), "cloud.bolt.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "多云"), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: nil), "questionmark.circle.fill")
}

private func testWmoWeatherCodesMapToSymbols() throws {
    // WMO codes via the "wmo:" prefixed icon identifier (Open-Meteo provider)
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:0", condition: nil), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:3", condition: nil), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:45", condition: nil), "cloud.fog.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:61", condition: nil), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:71", condition: nil), "cloud.snow.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:95", condition: nil), "cloud.bolt.rain.fill")
    // Direct WMO code mapper
    try expectEqual(WeatherIconMapper.symbolName(wmoCode: 0), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(wmoCode: 65), "cloud.heavyrain.fill")
    // English condition fallback (Open-Meteo conditions are in English)
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Clear sky"), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Moderate rain"), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Thunderstorm"), "cloud.bolt.rain.fill")
    try expectEqual(WeatherService.wmoConditionText(0), "Clear sky")
    try expectEqual(WeatherService.wmoConditionText(61), "Slight rain")
    try expectEqual(WeatherService.wmoConditionText(95), "Thunderstorm")
}

private func testOpenMeteoForecastMapsToSnapshot() async throws {
    let directory = try makeTestDirectory("openmeteo-forecast")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)
    var geocodingRequests = 0

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            geocodingRequests += 1
            throw URLError(.badURL)
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "utc_offset_seconds": 7200,
                  "timezone": "Europe/Berlin",
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 18.5,
                    "relative_humidity_2m": 62,
                    "apparent_temperature": 17.8,
                    "weather_code": 0,
                    "wind_speed_10m": 12.3,
                    "wind_direction_10m": 180,
                    "precipitation": 0.0
                  },
                  "hourly": {
                    "time": ["2026-07-25T10:00", "2026-07-25T11:00"],
                    "temperature_2m": [18.5, 19.0],
                    "weather_code": [0, 1],
                    "precipitation_probability": [10, 20],
                    "precipitation": [0.0, 0.1]
                  },
                  "daily": {
                    "time": ["2026-07-25", "2026-07-26"],
                    "weather_code": [0, 61],
                    "temperature_2m_max": [25.4, 22.0],
                    "temperature_2m_min": [13.0, 14.0],
                    "precipitation_probability_max": [10, 80],
                    "precipitation_sum": [0.0, 2.5]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "current": {
                    "us_aqi": 46,
                    "pm2_5": 5.4,
                    "pm10": 11.0,
                    "ozone": 45.3,
                    "nitrogen_dioxide": 8.2
                  }
                }
                """
            )
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(
        cacheURL: store.weatherCacheURL,
        client: client,
        now: { Date(timeIntervalSince1970: 1_784_968_200) }
    )
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expectEqual(snapshot.timeZoneIdentifier, "Europe/Berlin")
        try expectEqual(snapshot.current?.observedAt, Date(timeIntervalSince1970: 1_784_966_400))
        try expectEqual(snapshot.current?.temperatureCelsius, 18.5)
        try expectEqual(snapshot.current?.condition, "Clear sky")
        try expectEqual(snapshot.current?.icon, "wmo:0")
        try expectEqual(snapshot.hourly.count, 2)
        try expectEqual(snapshot.hourly.first?.condition, "Clear sky")
        try expectEqual(snapshot.daily.count, 2)
        try expectEqual(snapshot.daily.first?.tempMax, 25.4)
        try expectEqual(snapshot.daily.last?.condition, "Slight rain")
        try expectEqual(snapshot.daily.last?.precipitationProbabilityPercent, 80)
        try expect(snapshot.minutely.isEmpty, "Open-Meteo has no minutely endpoint")
        try expectEqual(snapshot.airQuality?.aqi, 46)
        try expectEqual(snapshot.airQuality?.category, "Good")
        try expectEqual(snapshot.airQuality?.pm25, 5.4)
        try expectEqual(geocodingRequests, 0)
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo forecast should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoHandlesSparseArraysAndLocalTime() async throws {
    let directory = try makeTestDirectory("openmeteo-sparse-timezone")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: -118.24, latitude: 34.05)

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "utc_offset_seconds": -25200,
                  "timezone": "America/Los_Angeles",
                  "current": {
                    "time": "2026-07-25T10:30",
                    "temperature_2m": 24.0,
                    "weather_code": 0
                  },
                  "hourly": {
                    "time": ["2026-07-25T00:00", "2026-07-25T10:00", "2026-07-25T11:00"],
                    "temperature_2m": [18.0, null],
                    "weather_code": [0],
                    "precipitation_probability": [5, null, 20],
                    "precipitation": []
                  },
                  "daily": {
                    "time": ["2026-07-25"],
                    "weather_code": [],
                    "temperature_2m_max": [30.0],
                    "temperature_2m_min": [17.0]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":42}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(
        cacheURL: store.weatherCacheURL,
        client: client,
        now: { Date(timeIntervalSince1970: 1_785_000_600) }
    )

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.timeZoneIdentifier, "America/Los_Angeles")
        try expectEqual(snapshot.hourly.count, 2)
        try expectEqual(snapshot.hourly.first?.forecastAt, Date(timeIntervalSince1970: 1_784_998_800))
        try expectEqual(snapshot.hourly.first?.temperatureCelsius, nil)
        try expectEqual(snapshot.hourly.last?.precipitationProbabilityPercent, 20)
        try expectEqual(snapshot.hourly.last?.precipitationMillimeters, nil)
        try expectEqual(snapshot.daily.first?.date, Date(timeIntervalSince1970: 1_784_962_800))
        try expectEqual(
            DateFormatter.cached(
                format: "EEE",
                timeZoneIdentifier: snapshot.timeZoneIdentifier
            ).string(from: snapshot.daily[0].date),
            "Sat"
        )
    case .failure(let error):
        throw TestFailure(message: "sparse Open-Meteo response should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoNeedsOnlyLocation() async throws {
    let directory = try makeTestDirectory("openmeteo-setup")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = WeatherService(cacheURL: store.weatherCacheURL)
    var config = AppConfig.default
    // Open-Meteo requires only a location — no apiHost/keyID/projectID.
    config.weather.location = WeatherLocationConfig(name: "Berlin", longitude: 13.41, latitude: 52.52)

    let client = MockHTTPClient { request in
        // Any Open-Meteo endpoint returns valid data so the fetch succeeds.
        try httpResponse(
            for: request,
            json: """
            {
              "current": {
                "time": "2026-07-25T10:00",
                "temperature_2m": 18.5,
                "relative_humidity_2m": 62,
                "apparent_temperature": 17.8,
                "weather_code": 3,
                "wind_speed_10m": 12.3,
                "wind_direction_10m": 180,
                "precipitation": 0.0
              },
              "daily": {
                "time": ["2026-07-25"],
                "weather_code": [3],
                "temperature_2m_max": [25.4],
                "temperature_2m_min": [13.0],
                "precipitation_probability_max": [10],
                "precipitation_sum": [0.0]
              }
            }
            """
        )
    }

    let serviceWithClient = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await serviceWithClient.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expect(snapshot.current != nil, "Open-Meteo should produce current weather")
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo should succeed with location only, got \(error)", file: #fileID, line: #line)
    }

    // Sanity: the no-client service should not report a setupRequired for missing
    // apiHost (the QWeather-specific gate). It may fail with network, but not setup.
    _ = service
}

private func testOpenMeteoPartialKeepsCachedAirQuality() async throws {
    let directory = try makeTestDirectory("openmeteo-partial")
    let store = ConfigStore(configDirectoryURL: directory)

    // Seed a cached snapshot with air quality data.
    var cached = makeWeatherSnapshot()
    cached = WeatherSnapshot(
        provider: .openMeteo,
        locationName: cached.locationName,
        locationID: cached.locationID,
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: cached.current,
        hourly: cached.hourly,
        daily: cached.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: AirQuality(aqi: 42, category: "Good", primaryPollutantName: "PM2.5", pm25: 10, pm10: 18, ozone: 45, nitrogenDioxide: 8),
        attributionURL: "https://open-meteo.com/",
        updatedAt: Date(),
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(cached, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 20.0,
                    "weather_code": 1
                  },
                  "daily": {
                    "time": ["2026-07-25"],
                    "weather_code": [1],
                    "temperature_2m_max": [24.0],
                    "temperature_2m_min": [14.0]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            // Air quality fails — should fall back to cached air quality.
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.temperatureCelsius, 20.0)
        try expectEqual(snapshot.airQuality?.aqi, 42)
        try expect(snapshot.errorMessage != nil, "partial snapshot should retain the air quality error")
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo partial should succeed with cached AQI, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoRejectsIncompatibleCachedAirQuality() async throws {
    let directory = try makeTestDirectory("openmeteo-incompatible-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(makeWeatherSnapshot(), to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 120, latitude: 30)
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "timezone": "Asia/Shanghai",
                  "utc_offset_seconds": 28800,
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 27.0,
                    "weather_code": 1
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expectEqual(snapshot.current?.temperatureCelsius, 27)
        try expectEqual(snapshot.airQuality, nil)
        try expect(snapshot.errorMessage != nil, "failed AQI request should remain visible")
    case .failure(let error):
        throw TestFailure(message: "forecast should succeed without incompatible cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoRejectsCachedAirQualityFromAnotherLocation() async throws {
    let directory = try makeTestDirectory("openmeteo-other-location-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let oldLocation = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Berlin",
        locationID: "2950159",
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(oldLocation, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 120, latitude: 30)
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "timezone": "Asia/Shanghai",
                  "utc_offset_seconds": 28800,
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 27.0,
                    "weather_code": 1
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.timeZoneIdentifier, "Asia/Shanghai")
        try expectEqual(snapshot.current?.observedAt, Date(timeIntervalSince1970: 1_784_944_800))
        guard let observedAt = snapshot.current?.observedAt else {
            throw TestFailure(message: "Shanghai current time should parse", file: #fileID, line: #line)
        }
        try expectEqual(
            DateFormatter.cached(
                format: "HH EEE",
                timeZoneIdentifier: snapshot.timeZoneIdentifier
            ).string(from: observedAt),
            "10 Sat"
        )
        try expectEqual(snapshot.airQuality, nil)
    case .failure(let error):
        throw TestFailure(message: "new location forecast should not use old cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoChangedNameInvalidatesCachedCoordinates() async throws {
    let directory = try makeTestDirectory("openmeteo-changed-name")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let oldLocation = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Berlin",
        locationID: "2950159",
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(oldLocation, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "Potsdam", longitude: 13.41, latitude: 52.52)
    var geocodingRequests = 0
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            geocodingRequests += 1
            if geocodingRequests > 1 {
                throw URLError(.timedOut)
            }
            return try httpResponse(
                for: request,
                json: "{\"results\":[{\"id\":2852458,\"name\":\"Potsdam\",\"latitude\":52.40,\"longitude\":13.06}]}"
            )
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":21,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":38}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)
    let secondResult = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(geocodingRequests, 1)
        try expectEqual(snapshot.locationName, "Potsdam")
        try expectEqual(snapshot.longitude, 13.06)
        try expectEqual(snapshot.latitude, 52.40)
    case .failure(let error):
        throw TestFailure(message: "changed place name should resolve again, got \(error)", file: #fileID, line: #line)
    }
    switch secondResult {
    case .success(let snapshot):
        try expectEqual(geocodingRequests, 1)
        try expectEqual(snapshot.longitude, 13.06)
        try expectEqual(snapshot.latitude, 52.40)
    case .failure(let error):
        throw TestFailure(message: "resolved name cache should survive a later lookup outage, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoGeocodingSeparatesNamesAndCoordinates() async throws {
    let directory = try makeTestDirectory("openmeteo-geocoding-privacy")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "Berlin", longitude: nil, latitude: nil)
    let lock = NSLock()
    var geocodingRequests = 0
    var geocodingReceivedName = false
    var dataEndpointsReceivedCoordinates = 0

    let client = MockHTTPClient { request in
        let query = request.url?.query ?? ""
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            lock.withLock {
                geocodingRequests += 1
                geocodingReceivedName = query.contains("name=Berlin")
                    && !query.contains("latitude=")
                    && !query.contains("longitude=")
            }
            return try httpResponse(
                for: request,
                json: "{\"results\":[{\"id\":2950159,\"name\":\"Berlin canonical\",\"latitude\":52.52,\"longitude\":13.41}]}"
            )
        case "api.open-meteo.com":
            if query.contains("latitude=52.52")
                && query.contains("longitude=13.41")
                && !query.contains("name=") {
                lock.withLock { dataEndpointsReceivedCoordinates += 1 }
            }
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":20,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            if query.contains("latitude=52.52")
                && query.contains("longitude=13.41")
                && !query.contains("name=") {
                lock.withLock { dataEndpointsReceivedCoordinates += 1 }
            }
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":35}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    _ = await service.fetch(config: config)
    _ = await service.fetch(config: config)

    try expect(geocodingReceivedName, "geocoding should receive only the configured place name")
    try expectEqual(geocodingRequests, 1)
    try expectEqual(dataEndpointsReceivedCoordinates, 4)
}

private func testQWeatherDailyAndAirQualityFetch() async throws {
    let directory = try makeTestDirectory("qweather-daily-aqi")
    let store = ConfigStore(configDirectoryURL: directory)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"now\":{\"temp\":\"28\",\"text\":\"多云\",\"icon\":\"101\"},\"fxLink\":\"https://www.qweather.com\"}")
        case "/v7/weather/24h":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"hourly\":[],\"fxLink\":\"https://www.qweather.com\"}")
        case "/v7/weather/7d":
            return try httpResponse(
                for: request,
                json: """
                {
                  "code": "200",
                  "fxLink": "https://www.qweather.com",
                  "daily": [
                    {
                      "fxDate": "2026-07-25",
                      "tempMax": "31",
                      "tempMin": "24",
                      "iconDay": "100",
                      "textDay": "晴",
                      "precip": "0.0"
                    },
                    {
                      "fxDate": "2026-07-26",
                      "tempMax": "29",
                      "tempMin": "23",
                      "iconDay": "305",
                      "textDay": "小雨",
                      "precip": "5.2"
                    }
                  ]
                }
                """
            )
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            // Air quality v1 endpoint — path contains /airquality/v1/current/
            if (request.url?.path.contains("/airquality/v1/current/")) == true {
                return try httpResponse(
                    for: request,
                    json: """
                    {
                      "indexes": [
                        {
                          "code": "us-epa",
                          "name": "AQI (US)",
                          "aqi": 46,
                          "category": "Good",
                          "primaryPollutant": { "code": "pm2p5", "name": "PM 2.5" }
                        }
                      ],
                      "pollutants": [
                        { "code": "pm2p5", "name": "PM 2.5", "concentration": { "value": 11.0, "unit": "μg/m3" } },
                        { "code": "pm10", "name": "PM 10", "concentration": { "value": 18.0, "unit": "μg/m3" } }
                      ]
                    }
                    """
                )
            }
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .qweather)
        try expectEqual(snapshot.current?.condition, "多云")
        try expectEqual(snapshot.daily.count, 2)
        try expectEqual(snapshot.daily.first?.tempMax, 31)
        try expectEqual(snapshot.daily.last?.condition, "小雨")
        try expectEqual(snapshot.daily.last?.precipitationMillimeters, 5.2)
        try expectEqual(snapshot.airQuality?.aqi, 46)
        try expectEqual(snapshot.airQuality?.category, "Good")
        try expectEqual(snapshot.airQuality?.primaryPollutantName, "PM 2.5")
        try expectEqual(snapshot.airQuality?.pm25, 11.0)
        try expectEqual(snapshot.airQuality?.pm10, 18.0)
    case .failure(let error):
        throw TestFailure(message: "QWeather daily+AQI should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testQWeatherAirQualityUsesPathParams() async throws {
    let directory = try makeTestDirectory("qweather-aqi-path")
    let store = ConfigStore(configDirectoryURL: directory)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    var capturedPath: String?
    let client = MockHTTPClient { request in
        let path = request.url?.path ?? ""
        if path.contains("/airquality/v1/current/") {
            capturedPath = path
            return try httpResponse(
                for: request,
                json: """
                {
                  "indexes": [
                    { "code": "us-epa", "aqi": 46, "category": "Good" }
                  ]
                }
                """
            )
        }
        // Other endpoints return empty/minimal success.
        return try httpResponse(for: request, json: "{\"code\":\"200\"}")
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    _ = await service.fetch(config: config)

    guard let path = capturedPath else {
        throw TestFailure(message: "air quality request should have been made", file: #fileID, line: #line)
    }
    // The lat/lon should be embedded in the path, not as query params.
    try expect(path.contains("/airquality/v1/current/39.92/116.41"), "AQI path should embed lat/lon: \(path)")
    try expect(!path.contains("location="), "AQI path should not use location query param")
}

private func testQWeatherRejectsOpenMeteoCache() async throws {
    let directory = try makeTestDirectory("qweather-openmeteo-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let openMeteoCache = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Configured Location",
        locationID: nil,
        longitude: 116.41,
        latitude: 39.92,
        timeZoneIdentifier: "Asia/Shanghai",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(openMeteoCache, to: store.weatherCacheURL)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try httpResponse(
                for: request,
                json: "{\"code\":\"200\",\"now\":{\"temp\":\"28\",\"text\":\"晴\",\"icon\":\"100\"}}"
            )
        case "/v7/weather/24h", "/v7/weather/7d":
            return try httpResponse(for: request, json: "{\"code\":\"200\"}")
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            if request.url?.path.contains("/airquality/v1/current/") == true {
                throw URLError(.timedOut)
            }
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .qweather)
        try expectEqual(snapshot.current?.condition, "晴")
        try expectEqual(snapshot.airQuality, nil)
        try expectEqual(snapshot.timeZoneIdentifier, nil)
    case .failure(let error):
        throw TestFailure(message: "QWeather should not inherit Open-Meteo cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testAqiValueAndColorMapping() throws {
    try expectEqual(WeatherService.usAqiCategory(0), "Good")
    try expectEqual(WeatherService.usAqiCategory(50), "Good")
    try expectEqual(WeatherService.usAqiCategory(51), "Moderate")
    try expectEqual(WeatherService.usAqiCategory(100), "Moderate")
    try expectEqual(WeatherService.usAqiCategory(150), "Unhealthy for Sensitive")
    try expectEqual(WeatherService.usAqiCategory(200), "Unhealthy")
    try expectEqual(WeatherService.usAqiCategory(300), "Very Unhealthy")
    try expectEqual(WeatherService.usAqiCategory(301), "Hazardous")
    try expectEqual(WeatherService.usAqiCategory(nil), AirQuality.unknownCategory)
}

private func testStockFetchPreservesPerSymbolCache() async throws {
    let directory = try makeTestDirectory("partial-stock")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(
        StockSnapshot(
            quotes: [makeQuote(symbol: "MSFT", name: "Microsoft")],
            fetchedAt: Date(timeIntervalSince1970: 100)
        ),
        to: store.stockCacheURL
    )

    let client = MockHTTPClient { request in
        if request.url?.path == "/v7/finance/quote" {
            return try httpResponse(
                for: request,
                json: yahooBatchJSON(symbol: "AAPL", price: 125)
            )
        }
        throw URLError(.cannotConnectToHost)
    }
    let service = StockService(cacheURL: store.stockCacheURL, client: client)
    let result = await service.fetch(symbols: ["AAPL", "MSFT"])

    switch result {
    case .success(let quotes):
        try expectEqual(quotes.map(\.symbol), ["AAPL", "MSFT"])
        try expectEqual(quotes.map(\.isCached), [false, true])
    case .failure(let error):
        throw TestFailure(message: "expected partial success, got \(error)", file: #fileID, line: #line)
    }
}

@MainActor
private func testConfigReloadIgnoresStaleStockResponse() async throws {
    let directory = try makeTestDirectory("stock-cancellation")
    let store = ConfigStore(configDirectoryURL: directory)
    let client = MockHTTPClient { request in
        guard request.url?.path == "/v7/finance/quote" else {
            throw URLError(.cannotConnectToHost)
        }

        let symbol = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "symbols" })?
            .value ?? "UNKNOWN"
        if symbol == "OLD" {
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        return try httpResponse(for: request, json: yahooBatchJSON(symbol: symbol, price: symbol == "NEW" ? 200 : 100))
    }

    var config = AppConfig.default
    config.pages.enabled = [.market]
    config.market.symbols = ["OLD"]
    let stockService = StockService(cacheURL: store.stockCacheURL, client: client)
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        stockService: stockService
    )
    model.start()
    defer { model.stop() }

    try await Task.sleep(nanoseconds: 50_000_000)
    var reloaded = config
    reloaded.market.symbols = ["NEW"]
    model.apply(config: reloaded)

    try await Task.sleep(nanoseconds: 550_000_000)
    try expectEqual(model.quotes.map(\.symbol), ["NEW"])
    try expectEqual(model.stockStatus, .live)
}

private func testWeatherConcurrentEndpointsAndFormatterCache() async throws {
    let tz = TimeZone(secondsFromGMT: 7200)
    let firstFormatter = DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm", timeZone: tz)
    let secondFormatter = DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm", timeZone: tz)
    try expect(firstFormatter === secondFormatter, "DateFormatter.cached should reuse thread-local formatter instances")
    try expect(ISO8601DateFormatter.cached() === ISO8601DateFormatter.cached(), "ISO8601DateFormatter.cached should reuse thread-local formatter instances")

    let directory = try makeTestDirectory("weather-concurrent")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)

    let lock = NSLock()
    var inFlight = 0
    var maxConcurrentInFlight = 0

    let client = MockHTTPClient { request in
        lock.withLock {
            inFlight += 1
            if inFlight > maxConcurrentInFlight {
                maxConcurrentInFlight = inFlight
            }
        }
        try await Task.sleep(nanoseconds: 40_000_000)
        lock.withLock {
            inFlight -= 1
        }
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":22,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":30}}")
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)
    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.temperatureCelsius, 22)
        try expectEqual(snapshot.airQuality?.aqi, 30)
        try expectEqual(maxConcurrentInFlight, 2)
    case .failure(let error):
        throw TestFailure(message: "concurrent weather fetch should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherWindDirectionBounds() throws {
    try expectEqual(WeatherService.windDirectionText(0), "N")
    try expectEqual(WeatherService.windDirectionText(180), "S")
    try expectEqual(WeatherService.windDirectionText(-10), "N")
    try expectEqual(WeatherService.windDirectionText(-90), "W")
    try expectEqual(WeatherService.windDirectionText(720), "N")
    try expectEqual(WeatherService.windDirectionText(.nan), nil)
    try expectEqual(WeatherService.windDirectionText(.infinity), nil)
    try expectEqual(WeatherService.weatherCodeIcon(.nan), nil)
    try expectEqual(WeatherService.wmoConditionText(.infinity), "N/A")
    try expectEqual(WeatherService.usAqiCategory(.nan), AirQuality.unknownCategory)
}

private func testWeatherDominantPollutantNormalization() throws {
    // PM2.5 at 45 ug/m3 (ratio ~1.27) is much worse than Ozone at 50 ug/m3 (ratio ~0.36).
    let dominant = WeatherService.dominantPollutant(
        pm25: 45,
        pm10: 50,
        ozone: 50,
        nitrogenDioxide: 20
    )
    try expectEqual(dominant, "PM2.5")

    let ozoneDominant = WeatherService.dominantPollutant(
        pm25: 5,
        pm10: 10,
        ozone: 180,
        nitrogenDioxide: 15
    )
    try expectEqual(ozoneDominant, "Ozone")
}

private func testQWeatherHTTPSAndPKCS8V2Parsing() async throws {
    try expect(!WeatherService.isSecureQWeatherHost("http://api.example.test"), "HTTP QWeather host must be rejected")
    try expect(WeatherService.isSecureQWeatherHost("https://api.example.test"), "HTTPS QWeather host must be allowed")
    try expect(WeatherService.isSecureQWeatherHost("api.example.test"), "bare QWeather host defaults to HTTPS")

    let directory = try makeTestDirectory("qweather-https-check")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.4, latitude: 52.5)
    config.weather.qweather.apiHost = "http://insecure.example.test"

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: MockHTTPClient { _ in
        throw URLError(.badURL)
    })
    let result = await service.fetch(config: config)
    guard case .failure(.setupRequired(let message)) = result else {
        throw TestFailure(message: "insecure HTTP host must fail with setupRequired, got \(result)", file: #fileID, line: #line)
    }
    try expect(message.contains("HTTPS"), "error message should mention HTTPS")

    // Construct a synthetic PKCS#8 v2 DER containing OID 1.3.101.112, 32-byte private key,
    // and trailing public key bytes deliberately containing 0x04 0x20.
    let expectedSeed = Data((0..<32).map { UInt8($0 + 1) })
    var pkcs8v2 = Data([0x30, 0x51, 0x02, 0x01, 0x01, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20])
    pkcs8v2.append(expectedSeed)
    // Trailing public key containing decoy 0x04 0x20 + 32 bytes
    pkcs8v2.append(contentsOf: [0x81, 0x23, 0x00, 0x04, 0x20])
    pkcs8v2.append(Data(repeating: 0xAA, count: 32))

    let extracted = WeatherService.ed25519RawPrivateKey(fromPKCS8DER: pkcs8v2)
    try expectEqual(extracted, expectedSeed)
}

private func testQWeatherDuplicatePollutantCodes() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    let directory = try makeTestDirectory("qweather-dup-pollutants")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"now\":{\"temp\":\"22\",\"text\":\"晴\",\"icon\":\"100\"}}")
        case "/v7/weather/24h":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"hourly\":[]}")
        case "/v7/weather/7d":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"daily\":[]}")
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        case "/airquality/v1/current/39.92/116.41":
            return try httpResponse(
                for: request,
                json: """
                {
                  "indexes": [{"code":"us-epa","aqi":42,"category":"Good"}],
                  "pollutants": [
                    {"code":"pm2p5","name":"PM 2.5","concentration":{"value":12.0}},
                    {"code":"pm2p5","name":"PM 2.5","concentration":{"value":99.0}}
                  ]
                }
                """
            )
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)
    guard case .success(let snapshot) = result else {
        throw TestFailure(message: "duplicate pollutant codes must not fail or trap, got \(result)", file: #fileID, line: #line)
    }
    try expectEqual(snapshot.airQuality?.pm25, 12.0)
}

private func testStockCacheDuplicateAndOrdering() throws {
    let directory = try makeTestDirectory("stock-cache-order")
    let cacheURL = directory.appendingPathComponent("stock-cache.json")
    let now = Date(timeIntervalSince1970: 1_000)
    let snapshot = StockSnapshot(
        quotes: [
            StockQuote(symbol: "NVDA", name: "NVIDIA", price: 120, change: 2, changePercent: 1.5, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false),
            StockQuote(symbol: "AAPL", name: "Apple", price: 210, change: 1, changePercent: 0.5, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false),
            StockQuote(symbol: "AAPL", name: "Apple Duplicate", price: 999, change: 0, changePercent: 0, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false)
        ],
        fetchedAt: now
    )
    try SecureFileStore.write(try JSONEncoder().encode(snapshot), to: cacheURL)

    let service = StockService(cacheURL: cacheURL)
    let loaded = service.loadCached(symbols: ["AAPL", "NVDA"])
    try expectEqual(loaded.map(\.symbol), ["AAPL", "NVDA"])
    try expectEqual(loaded.first?.price, 210)
    try expect(loaded.allSatisfy(\.isCached), "loaded cache items must be marked cached")
}

private func testNumericFormatterSafety() throws {
    try expectEqual((-1_250.55).formattedPrice(), "-" + (1_250.55).formattedPrice())
    try expectEqual(Double.nan.formattedPrice(), "0.00")
    try expectEqual(Double.infinity.formattedBytesPerSecond(), "0 KB/s")
    try expectEqual(Double.nan.formattedTemperature(unit: .celsius), "N/A")
    try expect(!UInt64.max.formattedBytes().isEmpty, "UInt64.max formatting must not trap")
}

private func testCanceledMarketRefreshCannotOverwriteNewerCache() async throws {
    let dir = try makeTestDirectory("market-cache-race")
    let cacheURL = dir.appendingPathComponent("stock-cache.json")

    let staleSecondGate = TestAsyncGate()
    let staleSecondStarted = TestAsyncFlag()
    let callCounter = TestRequestCounter()

    let client = MockHTTPClient { request in
        let urlString = request.url?.absoluteString ?? ""
        if urlString.contains("/v7/finance/quote") {
            throw URLError(.cannotFindHost)
        }
        let callIndex = await callCounter.increment(for: urlString)
        if urlString.contains("/AAPL?") {
            let price = callIndex == 1 ? 100.0 : 250.0
            return try httpResponse(for: request, json: yahooChartJSON(symbol: "AAPL", price: price))
        }
        if urlString.contains("/NVDA?") {
            if callIndex == 1 {
                await staleSecondStarted.mark()
                // Ignore task cancellation on purpose to simulate late network completion.
                await staleSecondGate.wait()
                return try httpResponse(for: request, json: yahooChartJSON(symbol: "NVDA", price: 500.0))
            }
            return try httpResponse(for: request, json: yahooChartJSON(symbol: "NVDA", price: 900.0))
        }
        throw URLError(.unsupportedURL)
    }

    let service = StockService(cacheURL: cacheURL, client: client)

    let staleTask = Task {
        await service.fetch(symbols: ["AAPL", "NVDA"])
    }
    try await eventually { await staleSecondStarted.value }

    // Cancel stale refresh (as hiding/locking the dashboard does).
    staleTask.cancel()
    service.cancelRequests()

    // Resume and run a fresh refresh that writes newer cache data.
    let freshResult = await service.fetch(symbols: ["AAPL", "NVDA"])
    guard case .success(let freshQuotes) = freshResult else {
        throw TestFailure(message: "fresh stock fetch should succeed", file: #fileID, line: #line)
    }
    try expectEqual(freshQuotes.map(\.price), [250.0, 900.0])

    // Release the canceled request's late completion and wait for it to settle.
    await staleSecondGate.open()
    _ = await staleTask.value

    let cachedAfter = service.loadCached(symbols: ["AAPL", "NVDA"])
    try expectEqual(cachedAfter.map(\.symbol), ["AAPL", "NVDA"])
    try expectEqual(cachedAfter.map(\.price), [250.0, 900.0])
}

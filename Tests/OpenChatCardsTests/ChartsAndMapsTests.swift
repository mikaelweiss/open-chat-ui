import Foundation
import Testing
import OpenChatCore
import OpenChatModels
@testable import OpenChatCharts
@testable import OpenChatMaps

private let context = CapabilityContext(conversationID: UUID())

@Suite("Charts capability")
struct ChartsCapabilityTests {
    private let groupedBars = #"""
    {"kind":"bar","title":"Visitors","subtitle":"By quarter","series":[
      {"name":"2025","points":[{"label":"Q1","y":120},{"label":"Q2","y":140}]},
      {"name":"2026","points":[{"label":"Q1","y":150},{"label":"Q2","y":90}]}
    ]}
    """#

    @Test("The tool schema requires kind, title, and series and lists every chart kind")
    func schema() throws {
        let tool = try #require(ChartsCapability().tools.first)
        #expect(tool.name == ChartsCapability.toolName)
        let parameters = tool.parameters.jsonValue
        #expect(parameters["required"] == ["kind", "title", "series"])
        #expect(parameters["properties"]?["kind"]?["enum"] == ["bar", "line", "area", "scatter"])
    }

    @Test("Grouped bars produce one chart card whose payload round-trips")
    func groupedBarsRoundTrip() async throws {
        let result = try await ChartsCapability().execute(toolName: ChartsCapability.toolName, argumentsJSON: groupedBars, context: context)
        #expect(!result.isError)
        let artifact = try #require(result.artifacts.first)
        #expect(result.artifacts.count == 1)
        #expect(artifact.capabilityID == CapabilityID.chart)
        let payload = try artifact.decodePayload(ChartPayload.self)
        #expect(payload.series.map(\.name) == ["2025", "2026"])
        #expect(payload == (try PayloadCoding.decode(ChartPayload.self, fromJSON: groupedBars)))
    }

    @Test("Malformed or empty chart data is an error, not a blank card", arguments: [
        "{",
        #"{"kind":"pie","title":"Nope","series":[]}"#,
        #"{"kind":"bar","title":"Empty","series":[{"name":"A","points":[]}]}"#
    ])
    func rejectsBadInput(json: String) async throws {
        let result = try await ChartsCapability().execute(toolName: ChartsCapability.toolName, argumentsJSON: json, context: context)
        #expect(result.isError)
        #expect(result.artifacts.isEmpty)
    }

    @Test("Tooltip entries list every series for a category, in series order")
    func tooltipEntries() throws {
        let data = ChartData(try PayloadCoding.decode(ChartPayload.self, fromJSON: groupedBars))
        #expect(data.categories == ["Q1", "Q2"])
        #expect(data.entries(forCategory: "Q2") == [.init(series: "2025", value: 140), .init(series: "2026", value: 90)])
        #expect(data.entries(forCategory: "Q9").isEmpty)
    }

    @Test("Non-finite values, duplicate series names, and blank names are cleaned up")
    func cleansData() {
        let payload = ChartPayload(kind: .line, title: "T", series: [
            .init(name: " ", points: [.init(label: "a", y: .nan), .init(label: "b", y: 2)]),
            .init(name: "Series 1", points: [.init(label: "a", y: 1)]),
            .init(name: "Other", points: [.init(label: "c", y: .infinity)])
        ])
        let data = ChartData(payload)
        #expect(data.seriesNames == ["Series 1", "Other"])
        #expect(data.payload.series[0].points == [.init(label: "b", y: 2)])
        #expect(data.payload.series[1].points.isEmpty)
    }

    @Test("Scatter charts use a numeric axis only when every point has an x value")
    func numericAxis() {
        let numeric = ChartData(ChartPayload(kind: .scatter, title: "T", series: [
            .init(name: "A", points: [.init(label: "1", x: 1, y: 2), .init(label: "4", x: 4, y: 3)])
        ]))
        #expect(numeric.usesNumericXAxis)
        #expect(numeric.nearestPoint(toX: 3.2)?.point.y == 3)

        let mixed = ChartData(ChartPayload(kind: .scatter, title: "T", series: [
            .init(name: "A", points: [.init(label: "1", x: 1, y: 2), .init(label: "b", y: 3)])
        ]))
        #expect(!mixed.usesNumericXAxis)
    }
}

/// Returns canned places so map tools never touch the network in tests.
private struct StubPlaceSearch: PlaceSearchProvider {
    var places: [PlaceListPayload.Place]

    func search(query: String, near: GeoCoordinate?, limit: Int) async throws -> [PlaceListPayload.Place] {
        Array(places.prefix(limit))
    }
}

@Suite("Maps and place lists")
struct MapsCapabilityTests {
    @Test("Pins with coordinates become a map card; invalid coordinates are dropped")
    func pins() async throws {
        let json = #"{"title":"Coffee","pins":[{"title":"A","latitude":47.6,"longitude":-122.3},{"title":"Bad","latitude":120,"longitude":0}]}"#
        let result = try await MapsCapability(searchProvider: nil).execute(toolName: MapsCapability.toolName, argumentsJSON: json, context: context)
        #expect(!result.isError)
        let payload = try #require(result.artifacts.first).decodePayload(MapPayload.self)
        #expect(payload.pins.map(\.title) == ["A"])
    }

    @Test("A query without pins uses the search provider")
    func searchFallback() async throws {
        let search = StubPlaceSearch(places: [
            .init(id: "s1", name: "Harbor Roasters", coordinate: GeoCoordinate(latitude: 47.6, longitude: -122.34)),
            .init(id: "s2", name: "No Coordinates")
        ])
        let result = try await MapsCapability(searchProvider: search).execute(toolName: MapsCapability.toolName, argumentsJSON: #"{"title":"Coffee","query":"coffee"}"#, context: context)
        let payload = try #require(result.artifacts.first).decodePayload(MapPayload.self)
        #expect(payload.pins.map(\.title) == ["Harbor Roasters"])
    }

    @Test("A query with search turned off says so plainly")
    func searchUnavailable() async throws {
        let result = try await MapsCapability(searchProvider: nil).execute(toolName: MapsCapability.toolName, argumentsJSON: #"{"title":"Coffee","query":"coffee"}"#, context: context)
        #expect(result.isError)
        #expect(result.output.contains("isn't available"))
    }

    @Test("Place lists keep highlights and drop links that aren't web links")
    func placeList() async throws {
        let json = #"{"title":"Scenic drives","places":[{"name":"Guanella Pass","summary":"A high mountain road.","highlights":["Fall colors","Seasonal road"],"websiteURL":"javascript:alert(1)","imageURL":"https://example.com/pass.jpg"}]}"#
        let result = try await PlaceListCapability(searchProvider: nil).execute(toolName: PlaceListCapability.toolName, argumentsJSON: json, context: context)
        let payload = try #require(result.artifacts.first).decodePayload(PlaceListPayload.self)
        let place = try #require(payload.places.first)
        #expect(place.websiteURL == nil)
        #expect(place.imageURL?.host() == "example.com")
        #expect(PlaceText.tagLine(for: place) == "Fall colors · Seasonal road")
    }

    @Test("Place counts and tag lines read naturally")
    func text() {
        #expect(PlaceText.countLabel(1) == "1 place")
        #expect(PlaceText.countLabel(3) == "3 places")
        #expect(PlaceText.tagLine(for: .init(name: "Museum", category: "Museum")) == "Museum")
        #expect(PlaceText.tagLine(for: .init(name: "Nothing")) == nil)
        #expect(PlaceText.categoryName("MKPOICategoryNationalPark") == "National park")
    }

    @Test("Map regions fit every pin and never collapse to zero")
    func regions() throws {
        let single = MapPayload(title: "One", pins: [.init(title: "A", coordinate: GeoCoordinate(latitude: 10, longitude: 20))])
        let singleRegion = try #require(MapRegionMath.region(for: single))
        #expect(singleRegion.center == GeoCoordinate(latitude: 10, longitude: 20))
        #expect(singleRegion.spanDegrees == MapRegionMath.defaultSpan)

        let pair = MapPayload(title: "Two", pins: [
            .init(title: "A", coordinate: GeoCoordinate(latitude: 10, longitude: 20)),
            .init(title: "B", coordinate: GeoCoordinate(latitude: 12, longitude: 20))
        ])
        let pairRegion = try #require(MapRegionMath.region(for: pair))
        #expect(pairRegion.center.latitude == 11)
        #expect(pairRegion.spanDegrees > 2)

        #expect(MapRegionMath.region(for: MapPayload(title: "None", pins: [])) == nil)
    }

    @Test("Apple Maps links carry the name and coordinate")
    func mapsLink() throws {
        let url = try #require(PlaceText.appleMapsURL(name: "Harbor Roasters", coordinate: GeoCoordinate(latitude: 47.6, longitude: -122.3)))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.host() == "maps.apple.com")
        #expect(items.contains(URLQueryItem(name: "q", value: "Harbor Roasters")))
        #expect(items.contains(URLQueryItem(name: "ll", value: "47.6,-122.3")))
    }
}

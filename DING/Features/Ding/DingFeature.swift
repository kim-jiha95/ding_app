import SwiftUI
import ComposableArchitecture
import MapKit

@Reducer
struct DingFeature {
    @ObservableState
    struct State: Equatable {
        var summary = DingSummary(encounters: 0, sentCount: 0, matchCount: 0, topLocations: 0, received: [], candidates: [], matches: [])
        var filter = DingFilter.default
        var errorMessage: String?
    }

    enum Action: Equatable {
        case task
        case loaded(DingSummary)
        case loadFailed(String)
        case maxDistanceChanged(Double)
        case minimumMinutesChanged(Double)
        case preferenceChanged(GenderPreference)
        case applyFilterTapped
    }

    @Dependency(\.appRepository) var appRepository
    @Dependency(\.sessionStorage) var sessionStorage
    @Dependency(\.socialStorage) var socialStorage

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                if let saved = socialStorage.loadDingFilter() {
                    state.filter = saved
                } else if let session = sessionStorage.loadSession() {
                    state.filter.preference = session.preference
                }
                state.errorMessage = nil
                return .run { [filter = state.filter] send in
                    do {
                        await send(.loaded(try await appRepository.dingSummary(true, true, filter)))
                    } catch {
                        await send(.loadFailed(error.localizedDescription))
                    }
                }
            case .applyFilterTapped:
                socialStorage.saveDingFilter(state.filter)
                state.errorMessage = nil
                return .run { [filter = state.filter] send in
                    do {
                        await send(.loaded(try await appRepository.dingSummary(true, true, filter)))
                    } catch {
                        await send(.loadFailed(error.localizedDescription))
                    }
                }
            case .loaded(let summary):
                state.summary = summary
                state.errorMessage = nil
                return .none
            case .loadFailed(let message):
                state.errorMessage = message.isEmpty ? "DING 목록을 불러오지 못했어요." : message
                return .none
            case .maxDistanceChanged(let value):
                state.filter.maxDistanceKM = value
                return .none
            case .minimumMinutesChanged(let value):
                state.filter.minimumEncounterMinutes = Int(value)
                return .none
            case .preferenceChanged(let preference):
                state.filter.preference = preference
                return .none
            }
        }
    }
}

struct DingView: View {
    let store: StoreOf<DingFeature>

    private var hotspots: [DingHotspot] {
        let grouped = Dictionary(grouping: store.summary.candidates) { encounter in
            let lat = (encounter.latitude * 1000).rounded() / 1000
            let lon = (encounter.longitude * 1000).rounded() / 1000
            return "\(encounter.place)-\(lat)-\(lon)"
        }

        return grouped.values.compactMap { group in
            guard let first = group.first else { return nil }
            let paceValues = group.compactMap { paceMinutes(from: $0.averagePace) }
            let avgPace = paceValues.isEmpty ? first.averagePace : formatPace(minutesPerKM: paceValues.reduce(0, +) / Double(paceValues.count))
            return DingHotspot(
                title: first.place,
                runnerCount: group.count,
                averageEncounterMinutes: Int((Double(group.map(\.encounterMinutes).reduce(0, +)) / Double(group.count)).rounded()),
                averagePace: avgPace,
                latitude: group.map(\.latitude).reduce(0, +) / Double(group.count),
                longitude: group.map(\.longitude).reduce(0, +) / Double(group.count)
            )
        }
        .sorted {
            if $0.runnerCount == $1.runnerCount {
                return $0.title < $1.title
            }
            return $0.runnerCount > $1.runnerCount
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("DING")
                        .font(.system(size: 30, weight: .bold))
                    Text("활동 중인 러너 분포를 보고 러닝할 지역을 정해보세요.")
                        .font(.footnote)
                        .foregroundStyle(DingTheme.subtext)

                    if !hotspots.isEmpty {
                        HStack(spacing: 12) {
                            insightCard("추천 지역", hotspots[0].title)
                            insightCard("활동 러너", "\(store.summary.candidates.count)명")
                            insightCard("핫스팟", "\(hotspots.count)곳")
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("러닝 핫스팟 지도")
                            .font(.title3.bold())
                        if hotspots.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "map")
                                    .font(.title)
                                    .foregroundStyle(DingTheme.primary)
                                Text("아직 표시할 러너 분포가 없어요.")
                                    .font(.headline)
                                    .foregroundStyle(DingTheme.text)
                                Text("필터를 넓히거나 다른 조건으로 다시 찾아보세요.")
                                    .font(.footnote)
                                    .foregroundStyle(DingTheme.subtext)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 24))
                        } else {
                            Map {
                                ForEach(hotspots) { hotspot in
                                    Annotation(hotspot.title, coordinate: hotspot.coordinate) {
                                        VStack(spacing: 6) {
                                            Text("\(hotspot.runnerCount)")
                                                .font(.caption.weight(.heavy))
                                                .foregroundStyle(.white)
                                                .frame(minWidth: 28, minHeight: 28)
                                                .padding(.horizontal, 6)
                                                .background(DingTheme.primary)
                                                .clipShape(Capsule())
                                            Text(hotspot.title)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(DingTheme.text)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .background(.white)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                            }
                            .frame(height: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 24))
                        }
                    }

                    if !hotspots.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("지역별 러너 수")
                                    .font(.title3.bold())
                                Spacer()
                                Text("많은 순")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DingTheme.subtext)
                            }
                            ForEach(Array(hotspots.prefix(5).enumerated()), id: \.element.id) { index, hotspot in
                                hotspotRow(hotspot, rank: index + 1)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("탐색 필터")
                            .font(.title3.bold())
                        if let errorMessage = store.errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        Text("최대 거리 · \(store.filter.maxDistanceKM, specifier: "%.1f") km")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                        Slider(value: Binding(get: { store.filter.maxDistanceKM }, set: { store.send(.maxDistanceChanged($0)) }), in: 0.1...1.0, step: 0.1)
                            .tint(DingTheme.primary)
                        Text(store.filter.minimumEncounterMinutes == 0 ? "최소 마주침 시간 · 제한 없음" : "최소 마주침 시간 · \(store.filter.minimumEncounterMinutes)분")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                        Slider(value: Binding(get: { Double(store.filter.minimumEncounterMinutes) }, set: { store.send(.minimumMinutesChanged($0)) }), in: 0...20, step: 1)
                            .tint(DingTheme.primary)
                        HStack(spacing: 8) {
                            ForEach(GenderPreference.allCases, id: \.self) { preference in
                                Button(preference.rawValue) {
                                    store.send(.preferenceChanged(preference))
                                }
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(store.filter.preference == preference ? DingTheme.primary : DingTheme.card)
                                .foregroundStyle(store.filter.preference == preference ? .white : DingTheme.text)
                                .clipShape(Capsule())
                            }
                        }
                        Button("필터 적용") { store.send(.applyFilterTapped) }
                            .buttonStyle(PrimaryCTAButtonStyle())
                    }
                    .padding()
                    .background(DingTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                    if !store.summary.candidates.isEmpty {
                        Text("활동 중인 러너")
                            .font(.title3.bold())
                        ForEach(store.summary.candidates) { encounter in
                            HStack(spacing: 12) {
                                Circle().fill(Color.gray.opacity(0.3)).frame(width: 48, height: 48)
                                    .overlay(Text(String(encounter.runner.displayName.suffix(1))).fontWeight(.bold))
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(encounter.runner.displayName)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(DingTheme.text)
                                        if let gender = encounter.runner.gender {
                                            Text(gender.rawValue)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(DingTheme.subtext)
                                        }
                                    }
                                    Text("\(encounter.place) · \(encounter.encounterMinutes) min · \(encounter.distanceApartKM, specifier: "%.1f") km")
                                        .font(.footnote)
                                        .foregroundStyle(DingTheme.subtext)
                                }
                                Spacer()
                            }
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        }
                    }

                }
                .padding(24)
            }
            .task { store.send(.task) }
        }
    }

    private func hotspotRow(_ hotspot: DingHotspot, rank: Int) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(rank <= 3 ? DingTheme.primary.opacity(0.12) : DingTheme.line)
                    .frame(width: 48, height: 48)
                Text("\(rank)")
                    .font(.headline.bold())
                    .foregroundStyle(rank <= 3 ? DingTheme.primary : DingTheme.subtext)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(hotspot.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(DingTheme.text)
                Text("러너 \(hotspot.runnerCount)명 · 평균 \(hotspot.averageEncounterMinutes)분 · 페이스 \(hotspot.averagePace)")
                    .font(.footnote)
                    .foregroundStyle(DingTheme.subtext)
            }
            Spacer()
            Text("\(hotspot.runnerCount)명")
                .font(.subheadline.bold())
                .foregroundStyle(DingTheme.primary)
        }
        .padding()
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func insightCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DingTheme.subtext)
            Text(value)
                .font(.headline.bold())
                .foregroundStyle(DingTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func paceMinutes(from text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: "/km", with: "")
        let parts = cleaned.split(separator: "'")
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]) else { return nil }
        return minutes + (seconds / 60)
    }

    private func formatPace(minutesPerKM: Double) -> String {
        let totalSeconds = Int((minutesPerKM * 60).rounded())
        return String(format: "%d'%02d/km", totalSeconds / 60, totalSeconds % 60)
    }
}

private struct DingHotspot: Identifiable {
    let id = UUID()
    let title: String
    let runnerCount: Int
    let averageEncounterMinutes: Int
    let averagePace: String
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

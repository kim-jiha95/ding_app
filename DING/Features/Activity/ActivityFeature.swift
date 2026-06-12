import SwiftUI
import ComposableArchitecture
import MapKit

@Reducer
struct ActivityFeature {
    @ObservableState
    struct State: Equatable {
        var runs: [RunRecord] = []
        @Presents var detail: ActivityDetailFeature.State?
    }

    enum Action: Equatable {
        case task
        case loaded([RunRecord])
        case runTapped(RunRecord)
        case detail(PresentationAction<ActivityDetailFeature.Action>)
    }

    @Dependency(\.appRepository) var appRepository

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return .run { send in
                    await send(.loaded(try await appRepository.activity()))
                }
            case .loaded(let runs):
                state.runs = runs
                return .none
            case .runTapped(let run):
                state.detail = ActivityDetailFeature.State(run: run)
                return .none
            case .detail:
                return .none
            }
        }
        .ifLet(\.$detail, action: \.detail) {
            ActivityDetailFeature()
        }
    }
}

@Reducer
struct ActivityDetailFeature {
    @ObservableState
    struct State: Equatable {
        var run: RunRecord
    }

    enum Action: Equatable {
        case closeTapped
    }

    var body: some ReducerOf<Self> {
        Reduce { _, _ in .none }
    }
}

struct ActivityView: View {
    let store: StoreOf<ActivityFeature>

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Activity")
                        .font(.system(size: 30, weight: .bold))
                    ForEach(store.runs) { run in
                        Button {
                            store.send(.runTapped(run))
                        } label: {
                            HStack {
                                Image(systemName: "figure.run").foregroundStyle(DingTheme.primary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(String(format: "%.1f km · %@", run.distanceKM, run.dateLabel))
                                        .fontWeight(.semibold)
                                    Text("\(run.duration) · \(run.averagePace) · \(run.calories) kcal")
                                        .font(.footnote)
                                        .foregroundStyle(DingTheme.subtext)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(DingTheme.subtext)
                            }
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(24)
            }
            .task { store.send(.task) }
            .sheet(store: store.scope(state: \.$detail, action: \.detail)) { detailStore in
                ActivityDetailView(store: detailStore)
            }
        }
    }
}

struct ActivityDetailView: View {
    let store: StoreOf<ActivityDetailFeature>
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(String(format: "%.1f km", store.run.distanceKM))
                        .font(.system(size: 52, weight: .heavy))
                    Text(store.run.dateLabel)
                        .foregroundStyle(DingTheme.subtext)
                    HStack(spacing: 12) {
                        detailCard("Time", store.run.duration)
                        detailCard("Avg Pace", store.run.averagePace)
                        detailCard("Calories", "\(store.run.calories)")
                    }
                    Map(position: $position) {
                        if !store.run.route.isEmpty {
                            MapPolyline(coordinates: store.run.route.map(\.coordinate))
                                .stroke(DingTheme.primary, lineWidth: 5)
                        }
                    }
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .onAppear {
                        if let first = store.run.route.first {
                            position = .region(MKCoordinateRegion(center: first.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                        }
                    }

                    if !store.run.splits.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Splits")
                                .font(.title3.bold())
                            ForEach(store.run.splits) { split in
                                HStack {
                                    Text("KM \(split.kilometer)").fontWeight(.semibold)
                                    Spacer()
                                    Text(split.splitTime)
                                    Text(split.paceText).foregroundStyle(DingTheme.subtext)
                                }
                                .padding()
                                .background(DingTheme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle("Run Detail")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func detailCard(_ title: String, _ value: String) -> some View {
        VStack(spacing: 8) {
            Text(value).font(.headline)
            Text(title).font(.caption).foregroundStyle(DingTheme.subtext)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

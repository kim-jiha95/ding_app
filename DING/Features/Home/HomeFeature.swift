import SwiftUI
import ComposableArchitecture

@Reducer
struct HomeFeature {
    @ObservableState
    struct State: Equatable {
        var rooms: [CrewRoom] = []
        var dashboard = DashboardStats(weeklyDistance: 0, monthlyDistance: 0, recentRuns: [])
        var userName = ""
        var todayDistanceKM: Double = 0
        var errorMessage: String?
        @Presents var createRoom: CreateCrewRoomFeature.State?
        @Presents var roomDetail: CrewRoomDetailFeature.State?
        @Presents var run: RunFeature.State?
    }

    enum Action: Equatable {
        case task
        case dashboardLoaded(DashboardStats)
        case userNameLoaded(String)
        case todayDistanceLoaded(Double)
        case roomsLoaded([CrewRoom])
        case loadFailed(String)
        case createRoomTapped
        case roomTapped(CrewRoom)
        case startRunTapped
        case createRoom(PresentationAction<CreateCrewRoomFeature.Action>)
        case roomDetail(PresentationAction<CrewRoomDetailFeature.Action>)
        case run(PresentationAction<RunFeature.Action>)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case showActivity
    }

    @Dependency(\.appRepository) var appRepository
    @Dependency(\.sessionStorage) var sessionStorage
    @Dependency(\.persistenceClient) var persistenceClient
    @Dependency(\.socialStorage) var socialStorage

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                state.errorMessage = nil
                return .run { send in
                    await send(.userNameLoaded(sessionStorage.loadSession()?.username ?? "러너"))
                    do {
                        async let dashboard = appRepository.dashboard()
                        async let todayDistance = persistenceClient.fetchTodayDistance()
                        let loadedDashboard = try await dashboard
                        let loadedTodayDistance = try await todayDistance
                        await send(.dashboardLoaded(loadedDashboard))
                        await send(.todayDistanceLoaded(loadedTodayDistance))
                        let rooms = synchronizedRooms(
                            rooms: socialStorage.loadCrewRooms(),
                            userName: sessionStorage.loadSession()?.username ?? "러너",
                            todayDistanceKM: loadedTodayDistance
                        )
                        socialStorage.saveCrewRooms(rooms)
                        await send(.roomsLoaded(rooms))
                    } catch {
                        await send(.loadFailed(error.localizedDescription))
                    }
                }

            case let .dashboardLoaded(dashboard):
                state.dashboard = dashboard
                return .none

            case let .userNameLoaded(userName):
                state.userName = userName.trimmingCharacters(in: .whitespacesAndNewlines)
                return .none

            case let .todayDistanceLoaded(distance):
                state.todayDistanceKM = distance
                return .none

            case let .roomsLoaded(rooms):
                state.rooms = rooms.sorted { $0.createdAt > $1.createdAt }
                return .none

            case let .loadFailed(message):
                state.errorMessage = message.isEmpty ? "홈 데이터를 불러오지 못했어요." : message
                return .none

            case .createRoomTapped:
                state.createRoom = CreateCrewRoomFeature.State(currentUserName: state.userName.isEmpty ? "러너" : state.userName)
                return .none

            case let .roomTapped(room):
                state.roomDetail = CrewRoomDetailFeature.State(room: room, currentUserName: state.userName, todayDistanceKM: state.todayDistanceKM)
                return .none

            case .startRunTapped:
                state.run = RunFeature.State(dingOn: false)
                return .none

            case let .createRoom(.presented(.delegate(.saved(room)))):
                var rooms = socialStorage.loadCrewRooms()
                rooms.insert(room, at: 0)
                let synced = synchronizedRooms(rooms: rooms, userName: state.userName, todayDistanceKM: state.todayDistanceKM)
                socialStorage.saveCrewRooms(synced)
                state.rooms = synced.sorted { $0.createdAt > $1.createdAt }
                state.createRoom = nil
                return .none

            case let .roomDetail(.presented(.delegate(.updated(room)))):
                var rooms = socialStorage.loadCrewRooms()
                if let index = rooms.firstIndex(where: { $0.id == room.id }) {
                    rooms[index] = room
                }
                let synced = synchronizedRooms(rooms: rooms, userName: state.userName, todayDistanceKM: state.todayDistanceKM)
                socialStorage.saveCrewRooms(synced)
                state.rooms = synced.sorted { $0.createdAt > $1.createdAt }
                if let updated = synced.first(where: { $0.id == room.id }) {
                    state.roomDetail = CrewRoomDetailFeature.State(room: updated, currentUserName: state.userName, todayDistanceKM: state.todayDistanceKM)
                }
                return .none

            case .run(.dismiss):
                return .send(.task)

            case .createRoom, .roomDetail, .run, .delegate:
                return .none
            }
        }
        .ifLet(\.$createRoom, action: \.createRoom) {
            CreateCrewRoomFeature()
        }
        .ifLet(\.$roomDetail, action: \.roomDetail) {
            CrewRoomDetailFeature()
        }
        .ifLet(\.$run, action: \.run) {
            RunFeature()
        }
    }
}

@Reducer
struct CreateCrewRoomFeature {
    @ObservableState
    struct State: Equatable {
        var currentUserName: String
        var title = ""
        var goalText = "10"
        var inviteNamesText = ""
        var errorMessage: String?
    }

    enum Action: Equatable {
        case titleChanged(String)
        case goalChanged(String)
        case inviteNamesChanged(String)
        case saveTapped
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case saved(CrewRoom)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .titleChanged(value):
                state.title = value
                state.errorMessage = nil
                return .none
            case let .goalChanged(value):
                state.goalText = value
                state.errorMessage = nil
                return .none
            case let .inviteNamesChanged(value):
                state.inviteNamesText = value
                state.errorMessage = nil
                return .none
            case .saveTapped:
                let title = state.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else {
                    state.errorMessage = "방 이름을 입력해주세요."
                    return .none
                }
                guard let goalKM = Double(state.goalText.replacingOccurrences(of: ",", with: ".")), goalKM > 0 else {
                    state.errorMessage = "목표 km를 올바르게 입력해주세요."
                    return .none
                }

                let names = state.inviteNamesText
                    .split(whereSeparator: { $0 == "," || $0 == "\n" })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let uniqueNames = Array(NSOrderedSet(array: names)) as? [String] ?? names

                guard uniqueNames.count <= 9 else {
                    state.errorMessage = "한 방에는 본인 포함 최대 10명까지 초대할 수 있어요."
                    return .none
                }

                let me = CrewMember(id: UUID(), name: state.currentUserName, todayDistanceKM: 0, isCurrentUser: true)
                let invited = uniqueNames.map { CrewMember(id: UUID(), name: $0, todayDistanceKM: 0, isCurrentUser: false) }
                let room = CrewRoom(
                    id: UUID(),
                    title: title,
                    goalKM: goalKM,
                    inviteCode: String(UUID().uuidString.prefix(6)).uppercased(),
                    createdAt: .now,
                    members: [me] + invited
                )
                return .send(.delegate(.saved(room)))

            case .delegate:
                return .none
            }
        }
    }
}

@Reducer
struct CrewRoomDetailFeature {
    @ObservableState
    struct State: Equatable {
        var room: CrewRoom
        var currentUserName: String
        var todayDistanceKM: Double
        @Presents var invite: InviteCrewMemberFeature.State?
    }

    enum Action: Equatable {
        case syncMyDistanceTapped
        case inviteTapped
        case invite(PresentationAction<InviteCrewMemberFeature.Action>)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case updated(CrewRoom)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .syncMyDistanceTapped:
                guard let index = state.room.members.firstIndex(where: { $0.isCurrentUser || $0.name == state.currentUserName }) else {
                    return .none
                }
                state.room.members[index].todayDistanceKM = state.todayDistanceKM
                return .send(.delegate(.updated(state.room)))

            case .inviteTapped:
                guard state.room.canInviteMore else { return .none }
                state.invite = InviteCrewMemberFeature.State(remainingSlots: state.room.maxMemberCount - state.room.members.count)
                return .none

            case let .invite(.presented(.delegate(.invited(name)))):
                guard state.room.members.count < state.room.maxMemberCount else { return .none }
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !state.room.members.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
                    return .none
                }
                state.room.members.append(CrewMember(id: UUID(), name: trimmed, todayDistanceKM: 0, isCurrentUser: false))
                state.invite = nil
                return .send(.delegate(.updated(state.room)))

            case .invite, .delegate:
                return .none
            }
        }
        .ifLet(\.$invite, action: \.invite) {
            InviteCrewMemberFeature()
        }
    }
}

@Reducer
struct InviteCrewMemberFeature {
    @ObservableState
    struct State: Equatable {
        var remainingSlots: Int
        var name = ""
        var errorMessage: String?
    }

    enum Action: Equatable {
        case nameChanged(String)
        case sendTapped
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case invited(String)
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .nameChanged(value):
                state.name = value
                state.errorMessage = nil
                return .none
            case .sendTapped:
                let trimmed = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    state.errorMessage = "초대할 이름을 입력해주세요."
                    return .none
                }
                return .send(.delegate(.invited(trimmed)))
            case .delegate:
                return .none
            }
        }
    }
}

struct HomeView: View {
    let store: StoreOf<HomeFeature>

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.userName.isEmpty ? "크루 러닝" : "\(store.userName)님의 크루 러닝")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(DingTheme.text)
                        Text("참가한 방에서 오늘 목표를 함께 달성해보세요")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                    }

                    HStack(spacing: 12) {
                        summaryCard("오늘", String(format: "%.1f km", store.todayDistanceKM), "figure.run")
                        summaryCard("이번 주", String(format: "%.1f km", store.dashboard.weeklyDistance), "calendar")
                    }

                    HStack(spacing: 12) {
                        Button(action: { store.send(.createRoomTapped) }) {
                            Label("방 만들기", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryCTAButtonStyle())

                        Button(action: { store.send(.startRunTapped) }) {
                            Label("러닝 시작", systemImage: "figure.run")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(DarkCTAButtonStyle())
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("참가한 방")
                                .font(.title3.bold())
                            Spacer()
                            Text("최대 10명")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DingTheme.subtext)
                        }

                        if let errorMessage = store.errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.red)
                        }

                        if store.rooms.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("아직 참가한 방이 없어요")
                                    .font(.headline)
                                    .foregroundStyle(DingTheme.text)
                                Text("방을 만들고 친구를 초대해 오늘 목표 km를 함께 채워보세요.")
                                    .font(.footnote)
                                    .foregroundStyle(DingTheme.subtext)
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                        } else {
                            ForEach(store.rooms) { room in
                                Button {
                                    store.send(.roomTapped(room))
                                } label: {
                                    roomCard(room)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(24)
            }
            .background(Color.white)
            .navigationBarTitleDisplayMode(.inline)
            .task { store.send(.task) }
            .sheet(store: store.scope(state: \.$createRoom, action: \.createRoom)) { createStore in
                CreateCrewRoomView(store: createStore)
            }
            .sheet(store: store.scope(state: \.$roomDetail, action: \.roomDetail)) { detailStore in
                CrewRoomDetailView(store: detailStore)
            }
            .fullScreenCover(store: store.scope(state: \.$run, action: \.run)) { runStore in
                RunFlowView(store: runStore)
            }
        }
    }

    private func summaryCard(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(DingTheme.primary)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DingTheme.subtext)
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(DingTheme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func roomCard(_ room: CrewRoom) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(room.title)
                        .font(.headline)
                        .foregroundStyle(DingTheme.text)
                    Text("초대 코드 \(room.inviteCode) · \(room.members.count)/\(room.maxMemberCount)명")
                        .font(.caption)
                        .foregroundStyle(DingTheme.subtext)
                }
                Spacer()
                Text(room.isCompleted ? "달성" : "진행 중")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(room.isCompleted ? DingTheme.success : DingTheme.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((room.isCompleted ? DingTheme.success : DingTheme.primary).opacity(0.12))
                    .clipShape(Capsule())
            }

            ProgressView(value: room.progress)
                .tint(room.isCompleted ? DingTheme.success : DingTheme.primary)

            HStack {
                Text(String(format: "%.1f / %.1f km", room.totalDistanceKM, room.goalKM))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DingTheme.text)
                Spacer()
                Text(String(format: "남은 %.1f km", room.remainingKM))
                    .font(.caption)
                    .foregroundStyle(DingTheme.subtext)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(room.members) { member in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(member.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DingTheme.text)
                            Text(String(format: "%.1f km", member.todayDistanceKM))
                                .font(.caption2)
                                .foregroundStyle(DingTheme.subtext)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(member.isCurrentUser ? DingTheme.primary.opacity(0.1) : DingTheme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
        .padding(18)
        .background(DingTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct CreateCrewRoomView: View {
    let store: StoreOf<CreateCrewRoomFeature>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("방 정보") {
                    TextField("예: 한강 20K 챌린지", text: Binding(get: { store.title }, set: { store.send(.titleChanged($0)) }))
                    TextField("목표 km", text: Binding(get: { store.goalText }, set: { store.send(.goalChanged($0)) }))
                        .keyboardType(.decimalPad)
                }

                Section("초대할 친구") {
                    TextField("이름을 쉼표나 줄바꿈으로 구분", text: Binding(get: { store.inviteNamesText }, set: { store.send(.inviteNamesChanged($0)) }), axis: .vertical)
                        .lineLimit(3...6)
                    Text("본인 포함 최대 10명까지 참여할 수 있어요.")
                        .font(.caption)
                        .foregroundStyle(DingTheme.subtext)
                }

                if let errorMessage = store.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("방 만들기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { store.send(.saveTapped) }
                }
            }
        }
    }
}

struct CrewRoomDetailView: View {
    let store: StoreOf<CrewRoomDetailFeature>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(store.room.title)
                            .font(.system(size: 28, weight: .bold))
                        Text("초대 코드 \(store.room.inviteCode)")
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(String(format: "%.1f / %.1f km", store.room.totalDistanceKM, store.room.goalKM))
                            .font(.title2.bold())
                        ProgressView(value: store.room.progress)
                            .tint(store.room.isCompleted ? DingTheme.success : DingTheme.primary)
                        Text(store.room.isCompleted ? "오늘 목표를 달성했어요!" : String(format: "%.1f km만 더 뛰면 목표 달성", store.room.remainingKM))
                            .font(.footnote)
                            .foregroundStyle(DingTheme.subtext)
                    }
                    .padding(18)
                    .background(DingTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("멤버")
                                .font(.title3.bold())
                            Spacer()
                            Text("\(store.room.members.count)/\(store.room.maxMemberCount)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DingTheme.subtext)
                        }

                        ForEach(store.room.members) { member in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(member.name)
                                        .fontWeight(.semibold)
                                    Text(member.isCurrentUser ? "내 기록" : "초대된 멤버")
                                        .font(.caption)
                                        .foregroundStyle(DingTheme.subtext)
                                }
                                Spacer()
                                Text(String(format: "%.1f km", member.todayDistanceKM))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .padding()
                            .background(DingTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }

                    Button("내 오늘 거리 반영") {
                        store.send(.syncMyDistanceTapped)
                    }
                    .buttonStyle(DarkCTAButtonStyle())

                    if store.room.canInviteMore {
                        Button("친구 초대") {
                            store.send(.inviteTapped)
                        }
                        .buttonStyle(PrimaryCTAButtonStyle())
                    }
                }
                .padding(24)
            }
            .navigationTitle("크루 방")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                }
            }
            .sheet(store: store.scope(state: \.$invite, action: \.invite)) { inviteStore in
                InviteCrewMemberView(store: inviteStore)
            }
        }
    }
}

struct InviteCrewMemberView: View {
    let store: StoreOf<InviteCrewMemberFeature>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("초대") {
                    TextField("친구 이름", text: Binding(get: { store.name }, set: { store.send(.nameChanged($0)) }))
                    Text("남은 자리: \(store.remainingSlots)명")
                        .font(.caption)
                        .foregroundStyle(DingTheme.subtext)
                }
                if let errorMessage = store.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("친구 초대")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("추가") { store.send(.sendTapped) }
                }
            }
        }
    }
}

private func synchronizedRooms(rooms: [CrewRoom], userName: String, todayDistanceKM: Double) -> [CrewRoom] {
    rooms.map { room in
        var room = room
        if let index = room.members.firstIndex(where: { $0.isCurrentUser || $0.name == userName }) {
            room.members[index].name = userName
            room.members[index].todayDistanceKM = todayDistanceKM
            room.members[index].isCurrentUser = true
        }
        return room
    }
}


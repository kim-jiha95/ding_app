import SwiftUI
import ComposableArchitecture

@Reducer
struct ChatFeature {
    @ObservableState
    struct State: Equatable {
        var currentUserID: UUID = UUID()
        var threads: [ChatThread] = []
        @Presents var room: ChatRoomFeature.State?
    }

    enum Action: Equatable {
        case task
        case loaded([ChatThread])
        case threadTapped(UUID)
        case room(PresentationAction<ChatRoomFeature.Action>)
    }

    @Dependency(\.appRepository) var appRepository
    @Dependency(\.sessionStorage) var sessionStorage

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                if let session = sessionStorage.loadSession() {
                    state.currentUserID = session.userID
                }
                return .run { send in
                    await send(.loaded(try await appRepository.chatThreads()))
                }
            case .loaded(let threads):
                state.threads = threads
                return .none
            case .threadTapped(let id):
                guard let index = state.threads.firstIndex(where: { $0.id == id }) else { return .none }
                state.threads[index].unreadCount = 0
                state.room = ChatRoomFeature.State(currentUserID: state.currentUserID, thread: state.threads[index], draft: "")
                return .run { [threads = state.threads] _ in
                    await appRepository.saveThreads(threads)
                }
            case .room(.presented(.sendTapped)):
                guard let room = state.room else { return .none }
                let updated = room.thread
                if let index = state.threads.firstIndex(where: { $0.id == updated.id }) {
                    state.threads.remove(at: index)
                }
                state.threads.insert(updated, at: 0)
                return .run { [updated] _ in
                    _ = await appRepository.upsertChatThread(updated)
                }
            case .room:
                return .none
            }
        }
        .ifLet(\.$room, action: \.room) {
            ChatRoomFeature()
        }
    }
}

@Reducer
struct ChatRoomFeature {
    @ObservableState
    struct State: Equatable {
        var currentUserID: UUID
        var thread: ChatThread
        var draft: String
    }

    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case sendTapped
    }

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none
            case .sendTapped:
                let trimmed = state.draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .none }
                let newMessage = ChatMessage(
                    id: UUID(),
                    senderID: state.currentUserID,
                    body: trimmed,
                    timestamp: Self.timestampText(from: .now)
                )
                state.thread.messages.append(newMessage)
                state.thread.preview = trimmed
                state.thread.unreadCount = 0
                state.draft = ""
                return .none
            }
        }
    }
}

private extension ChatRoomFeature {
    static func timestampText(from date: Date) -> String {
        AppFormatter.chatTimestamp(from: date)
    }
}

struct ChatListView: View {
    let store: StoreOf<ChatFeature>

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(store.threads) { thread in
                        chatThreadRow(thread)
                    }
                }
                .padding(24)
            }
            .navigationTitle("Chat")
            .task { store.send(.task) }
            .sheet(store: store.scope(state: \.$room, action: \.room)) { roomStore in
                NavigationStack { ChatRoomView(store: roomStore) }
            }
        }
    }

    @ViewBuilder
    private func chatThreadRow(_ thread: ChatThread) -> some View {
        Button {
            store.send(.threadTapped(thread.id))
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 52, height: 52)
                    .overlay(
                        Text(String(thread.participant.displayName.suffix(1)))
                            .fontWeight(.bold)
                            .foregroundStyle(DingTheme.text)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(thread.participant.displayName)
                            .fontWeight(.semibold)
                            .foregroundStyle(DingTheme.text)
                        if thread.participant.isOnline {
                            Text("Online")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(DingTheme.success)
                        }
                    }

                    Text(thread.preview.isEmpty ? "대화를 시작해보세요" : thread.preview)
                        .font(.footnote)
                        .foregroundStyle(DingTheme.subtext)
                        .lineLimit(1)
                }

                Spacer()

                if thread.unreadCount > 0 {
                    Text("\(thread.unreadCount)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(DingTheme.primary)
                        .clipShape(Circle())
                }
            }
            .padding()
            .background(DingTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

struct ChatRoomView: View {
    @Bindable var store: StoreOf<ChatRoomFeature>

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if store.thread.messages.isEmpty {
                    Text("아직 메시지가 없어요. 먼저 인사를 보내보세요.")
                        .font(.footnote)
                        .foregroundStyle(DingTheme.subtext)
                        .padding(24)
                } else {
                    VStack(spacing: 10) {
                        ForEach(store.thread.messages) { message in
                            HStack {
                                if message.isMine(currentUserID: store.currentUserID) { Spacer() }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(message.body)
                                        .padding(12)
                                        .background(message.isMine(currentUserID: store.currentUserID) ? DingTheme.primary : DingTheme.card)
                                        .foregroundStyle(message.isMine(currentUserID: store.currentUserID) ? .white : DingTheme.text)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                    Text(message.timestamp)
                                        .font(.caption2)
                                        .foregroundStyle(DingTheme.subtext)
                                }
                                if !message.isMine(currentUserID: store.currentUserID) { Spacer() }
                            }
                        }
                    }
                    .padding(24)
                }
            }
            HStack(spacing: 10) {
                TextField("Type a message...", text: $store.draft)
                    .textFieldStyle(.plain)
                Button {
                    store.send(.sendTapped)
                } label: {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(DingTheme.primary)
                }
            }
            .padding()
            .background(DingTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding()
        }
        .navigationTitle(store.thread.participant.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

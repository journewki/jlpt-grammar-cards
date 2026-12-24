import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.cardsPerSession) private var cardsPerSession = StudySettings().cardsPerSession
    @AppStorage(SettingsKey.reviewRatio) private var reviewRatio = StudySettings().reviewRatio
    @AppStorage(SettingsKey.showMeaning) private var showMeaning = false
    @AppStorage(SettingsKey.showFurigana) private var showFurigana = true
    @AppStorage(SettingsKey.autoPlaySpeech) private var autoPlaySpeech = false
    @AppStorage(SettingsKey.speechRate) private var speechRate = SpeechRate.normal.rawValue
    @Environment(Store.self) private var store
    @State private var restoreMessage: String?
    @State private var showRedeem = false

    var body: some View {
        Form {
            Section("이용권") {
                NavigationLink {
                    LicenseView()
                } label: {
                    LabeledContent {
                        Text(store.isUnlocked ? "이용 중" : "미구매")
                            .foregroundStyle(store.isUnlocked ? Color.green : Color.secondary)
                    } label: {
                        Label("평생 이용권", systemImage: store.isUnlocked ? "checkmark.seal.fill" : "crown.fill")
                    }
                }
                if !store.isUnlocked {
                    Button("코드 입력") { showRedeem = true }
                    Button("구매 복원") {
                        Task {
                            await store.restore()
                            restoreMessage = store.message
                            store.message = nil
                        }
                    }
                }
            }

            Section {
                Picker("한 번에 학습할 카드", selection: $cardsPerSession) {
                    ForEach(StudySettings.sessionSizeOptions, id: \.self) { Text("\($0)장").tag($0) }
                }
                VStack(alignment: .leading) {
                    Text("복습 카드 비율 \(Int((reviewRatio * 100).rounded()))%")
                    Slider(value: $reviewRatio, in: 0...0.8, step: 0.1)
                }
            } header: {
                Text("학습")
            } footer: {
                Text("한 사이클 중 이 비율만큼 복습할 때가 된 카드(모름 카드, 복습 날짜가 된 알고 있음 카드)가 나오고 나머지는 새 카드로 채워져요. 알고 있음을 누를 때마다 다음 복습까지 간격이 1일 → 3일 → 7일 → 14일 → 30일 → 60일 → 120일로 늘어나고, 모름을 누르면 처음부터 다시 시작해요. 처음 본 카드를 바로 알고 있음으로 하면 3일 뒤에 다시 나와요.")
            }

            Section("카드 표시") {
                Toggle("뜻 항상 보기", isOn: $showMeaning)
                Toggle("후리가나 표시", isOn: $showFurigana)
            }

            Section {
                Toggle("카드가 넘어갈 때 예문 자동 재생", isOn: $autoPlaySpeech)
                Picker("읽기 속도", selection: $speechRate) {
                    ForEach(SpeechRate.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Button("예문 소리 들어 보기") {
                    Speaker.shared.speak(markup: "{今日|きょう}はいい{天気|てんき}ですね。")
                }
            } header: {
                Text("소리")
            } footer: {
                Text("더 자연스러운 음성은 iPhone 설정 > 손쉬운 사용 > 읽기 및 말하기 > 음성 > 일본어에서 '향상된 음질' 음성을 내려받으면 자동으로 사용돼요.")
            }

            Section("정보") {
                ForEach(JLPTLevel.allCases) { level in
                    LabeledContent(level.displayName, value: "\(ContentStore.cards(level).count)개")
                }
            }
        }
        .navigationTitle("설정")
        .redeemOfferCode(isPresented: $showRedeem, store: store)
        .alert("알림", isPresented: Binding(get: { restoreMessage != nil },
                                          set: { if !$0 { restoreMessage = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(restoreMessage ?? "")
        }
    }
}

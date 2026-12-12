import SwiftUI

/// 키보드를 켜는 방법을 알려 주고, 바로 써 볼 입력칸을 줌
struct ContentView: View {
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("키보드 켜기") {
                    Text("설정 > 일반 > 키보드 > 키보드 > 새로운 키보드 추가 > Autolang")
                    Text("전체 접근 허용은 필요 없음. 이 키보드는 네트워크를 쓰지 않음.")
                        .foregroundStyle(.secondary)
                    Text("입력칸에서 🌐 키를 눌러 Autolang으로 바꿈.")
                        .foregroundStyle(.secondary)
                }
                Section("써 보기") {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .accessibilityIdentifier("tryField")
                    Text("영어 자판으로 `dkssudgktpdy`, `gksrmf`, `git push`를 쳐 보세요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Autolang")
        }
    }
}

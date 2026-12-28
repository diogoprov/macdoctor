import AppKit
import SwiftUI

/// Aparece no primeiro uso e, depois, pelo menu Ajuda.
struct WelcomeView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bem-vindo ao MacDoctor").font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text("O MacDoctor mostra o que ocupa espaço e como está a saúde do Mac. Medir não altera nada: só as telas "
                + "Limpeza e Duplicados movem arquivos, sempre para a Lixeira e depois de você revisar e confirmar.")
            Text("Acesso Total ao Disco").font(.headline).accessibilityAddTraits(.isHeader)
            Text("É opcional. Sem ele, o macOS não deixa medir algumas pastas, e os totais ficam menores que o real. "
                + "As telas avisam quando isso acontece.")
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Clique em Abrir Ajustes.")
                Text("2. Ligue o MacDoctor na lista. Se ele não estiver lá, use o botão + e escolha o app.")
                Text("3. Feche o MacDoctor e abra de novo.")
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Abrir Ajustes…", action: openFullDiskAccessSettings)
                Button("Continuar") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 500)
    }
}

func openFullDiskAccessSettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
}

/// Aviso curto. A cor fica só no ícone: texto laranja pequeno é difícil de ler no modo claro.
struct Caution: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.callout)
    }
}

/// Fala um aviso no VoiceOver. As buscas demoram, e a tela muda sozinha quando acabam.
@MainActor
func announce(_ text: String) {
    NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
        .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ])
}

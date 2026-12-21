import AppKit
import SwiftUI

struct MCPSettingsView: View {
    let integration: AgentIntegration
    @State private var appearance = ReviewAppearance(defaults: .standard)
    @State private var setup = false
    @State private var copyStatus = ""
    @State private var confirmRotation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Aparência")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("Aparência", selection: $appearance) {
                    ForEach(ReviewAppearance.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: appearance) {
                    appearance.save(to: .standard)
                    NSApp.appearance = appearance.appKitAppearance
                }
            }
            Divider()
            Text("Integração com agentes")
                .font(.system(size: 17, weight: .semibold))
            Toggle(isOn: Binding(get: {
                integration.state == .active || integration.state == .starting
            }, set: { integration.setEnabled($0) })) {
                Text("Ativar integração MCP")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            switch integration.state {
            case .disabled:
                Text("Ative a integração para receber revisões de agentes neste Mac.")
                    .foregroundStyle(.secondary)
            case .starting:
                ProgressView("Iniciando integração MCP…")
            case .active:
                HStack {
                    Text("Endereço local")
                    Spacer()
                    Text(AgentIntegration.address).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                HStack {
                    Button("Copiar configuração") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(AgentIntegration.configuration, forType: .string)
                        copyStatus = "Configuração copiada."
                        setup = true
                    }
                    Button("Renovar credencial") { confirmRotation = true }
                }
                Text("Mantenha o Markdown Review aberto para receber revisões.")
                    .foregroundStyle(.secondary)
                if let error = integration.error { Text(error).foregroundStyle(.red) }
            case .unavailable:
                Text(integration.error ?? "Não foi possível iniciar o MCP.")
                    .foregroundStyle(.red)
                Button("Tentar novamente") { integration.setEnabled(true) }
            }
            Spacer()
            if let policy = Bundle.main.url(forResource: "privacy", withExtension: "html") {
                Button("Política de privacidade") { NSWorkspace.shared.open(policy) }
                    .buttonStyle(.link)
            }
        }
        .padding(24)
        .sheet(isPresented: $setup) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Configurar o Codex").font(.title2)
                Text("Adicione a configuração copiada ao arquivo config.toml do Codex. Defina MARKDOWN_REVIEW_MCP_TOKEN no ambiente que inicia o Codex e reinicie o cliente com o Markdown Review aberto.")
                Text("Copie a credencial separadamente. Use-a apenas no ambiente do Codex e evite colá-la no chat.")
                Text(copyStatus).foregroundStyle(.secondary)
                HStack {
                    Button("Copiar credencial") {
                        integration.copyCredential()
                        copyStatus = "Credencial copiada."
                    }
                    .disabled(integration.state != .active)
                    Spacer()
                    Button("Concluir") { setup = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 440)
        }
        .confirmationDialog("Renovar credencial do MCP?", isPresented: $confirmRotation, titleVisibility: .visible) {
            Button("Renovar credencial", role: .destructive) {
                integration.rotateCredential()
                if integration.error == nil {
                    copyStatus = "Credencial renovada."
                    setup = true
                }
            }
        } message: {
            Text("A credencial anterior deixa de funcionar. Atualize a variável de ambiente do Codex.")
        }
    }
}

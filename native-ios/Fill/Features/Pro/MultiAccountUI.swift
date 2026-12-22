#if os(macOS)
import SwiftUI
import FillCore

extension AccountAccentTone {
    var swiftUIColor: Color {
        switch self {
        case .blue: return BrandPalette.accent
        case .teal: return BrandPalette.signal
        case .amber: return Color.orange
        case .purple: return Color.purple
        case .coral: return Color.pink
        case .slate: return Color.secondary
        }
    }
}

// MARK: - Confirmation Alert Modifier

struct MultiAccountSwitchAlertModifier: ViewModifier {
    @Bindable var store: MultiAccountStore

    func body(content: Content) -> some View {
        content.alert(
            "确认切换账号？",
            isPresented: Binding(
                get: { store.pendingConfirmation != nil },
                // SwiftUI may dismiss the alert before invoking the selected action.
                set: { presented in
                    guard !presented, let id = store.pendingConfirmation?.id else { return }
                    DispatchQueue.main.async {
                        if store.pendingConfirmation?.id == id { store.cancelPendingSwitch() }
                    }
                }
            ),
            presenting: store.pendingConfirmation
        ) { _ in
            Button("确认并切换", role: .destructive) {
                store.confirmPendingSwitch()
            }
            Button("取消", role: .cancel) {
                store.cancelPendingSwitch()
            }
        } message: { pending in
            Text(pending.message)
        }
    }
}

extension View {
    func multiAccountSwitchAlert(store: MultiAccountStore) -> some View {
        modifier(MultiAccountSwitchAlertModifier(store: store))
    }
}
#endif

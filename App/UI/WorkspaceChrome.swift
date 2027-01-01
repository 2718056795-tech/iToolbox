import SwiftUI
import UIKit

/// A loaded file replaces the tool's entry screen. Back returns to that
/// entry screen, and the trailing trash clears the loaded file or selection.
struct LoadedWorkspaceChrome: ViewModifier {
    let active: Bool
    let backTitle: String
    let trashTitle: String
    let trashIdentifier: String
    let backIdentifier: String
    let actionsDisabled: Bool
    let back: () -> Void
    let trash: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(active)
            .background(NavigationPopLock(locked: active))
            .toolbar {
                if active {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: back) {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                        }
                        .accessibilityLabel(backTitle)
                        .accessibilityIdentifier(backIdentifier)
                        .disabled(actionsDisabled)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive, action: trash) {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                        .accessibilityLabel(trashTitle)
                        .accessibilityIdentifier(trashIdentifier)
                        .disabled(actionsDisabled)
                    }
                }
            }
    }
}

extension View {
    func lockNavigationPop(_ locked: Bool) -> some View {
        background(NavigationPopLock(locked: locked))
    }

    func loadedWorkspace(active: Bool, backTitle: String = "返回选择文件",
                         trashTitle: String, trashIdentifier: String,
                         backIdentifier: String = "workspace-back",
                         actionsDisabled: Bool = false,
                         back: @escaping () -> Void, trash: @escaping () -> Void) -> some View {
        modifier(LoadedWorkspaceChrome(active: active, backTitle: backTitle, trashTitle: trashTitle,
                                       trashIdentifier: trashIdentifier, backIdentifier: backIdentifier,
                                       actionsDisabled: actionsDisabled,
                                       back: back, trash: trash))
    }
}

/// Swipe-back must follow the same one-level rule as the Back button.
private struct NavigationPopLock: UIViewControllerRepresentable {
    let locked: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.locked = locked
        controller.apply()
    }

    final class Controller: UIViewController {
        var locked = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }

        func apply() {
            navigationController?.interactivePopGestureRecognizer?.isEnabled = !locked
        }
    }
}

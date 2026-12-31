import SwiftUI

struct ConfirmationView<Content: View>: View {
  @Bindable var item: FooterItem
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let confirmation = item.confirmation, let suppressConfirmation = item.suppressConfirmation {
      content()
        .buttonAction {
          if suppressConfirmation.wrappedValue {
            item.action()
          } else {
            item.showConfirmation = true
          }
        }
        .confirmationDialog(title(confirmation), isPresented: $item.showConfirmation) {
          Text(confirmation.comment)
          Button(confirmation.confirm, role: .destructive) {
            item.action()
          }
          .accessibilityIdentifier("confirmation-confirm")
          Button(confirmation.cancel, role: .cancel) {}
        }
        .dialogSuppressionToggle(isSuppressed: suppressConfirmation)
    } else {
      content()
        .buttonAction {
          item.action()
        }
    }
  }

  /// Dynamic scope/count text when the item provides it (scoped clear),
  /// otherwise the static localized message.
  private func title(_ confirmation: FooterItem.Confirmation) -> Text {
    // Only resolve the dynamic scope/count while presenting, so ordinary
    // footer renders never query storage.
    if item.showConfirmation, let dynamicConfirmationMessage = item.dynamicConfirmationMessage {
      return Text(verbatim: dynamicConfirmationMessage())
    }
    return Text(confirmation.message)
  }
}

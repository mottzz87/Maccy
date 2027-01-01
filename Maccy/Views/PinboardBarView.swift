import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

extension PinboardColor {
  /// AppKit color used for the tag context-menu dots.
  var nsColor: NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
      green: CGFloat((hex >> 8) & 0xFF) / 255.0,
      blue: CGFloat(hex & 0xFF) / 255.0,
      alpha: 1
    )
  }
}

/// What the tag editor sheet is editing.
struct PinboardEditorTarget: Identifiable {
  enum Mode {
    case create
    case edit(id: String, currentName: String, currentColor: PinboardColor)
  }

  let id = UUID()
  let mode: Mode
}

/// Horizontal tag bar that sits immediately to the right of the search field
/// (ISS-453 / T-1162): user tags (colored dot + name) followed directly by the
/// `+` button that creates a new tag. There is no 「全部」 pill — clicking the
/// selected tag again clears the filter and returns to the whole clipboard.
/// Pills filter the strip, accept cards dragged from the strip, and show a
/// right-click menu to edit (rename + color), delete (tag only) or pick one of
/// eight colors.
struct PinboardBarView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.colorScheme) private var colorScheme

  @State private var store = PinboardStore.shared
  @State private var stripState = CardStripState.shared
  @State private var editorTarget: PinboardEditorTarget?
  @State private var boardPendingDeletion: Pinboard?

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(store.boards) { board in
          PinboardPillView(
            board: board,
            isActive: stripState.pinboardID == board.id,
            colorScheme: colorScheme,
            onSelect: { select(board) },
            onRename: {
              openEditor(.edit(id: board.id, currentName: board.name, currentColor: board.color))
            },
            onDelete: { beginDelete(board) },
            onColorChange: { color in
              store.setColor(color, forBoard: board.id)
            }
          )
        }
        addButton
      }
      .padding(.vertical, 2)
      .padding(.trailing, 4)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: 28)
    .excludeFromWindowMovableByBackground()
    .sheet(item: $editorTarget, onDismiss: {
      appState.isEditingItem = false
    }) { target in
      PinboardEditorView(target: target, store: store)
    }
    .alert(
      Text("pinboard_delete_title"),
      isPresented: deletionPresented,
      presenting: boardPendingDeletion
    ) { board in
      Button(LocalizedStringKey("pinboard_delete_confirm"), role: .destructive) {
        delete(board)
      }
      Button(LocalizedStringKey("pinboard_cancel"), role: .cancel) {
        boardPendingDeletion = nil
        appState.isEditingItem = false
      }
    } message: { board in
      Text(
        String(
          format: NSLocalizedString("pinboard_delete_message_format", comment: ""),
          board.name
        )
      )
    }
  }

  private var deletionPresented: Binding<Bool> {
    Binding(
      get: { boardPendingDeletion != nil },
      set: { newValue in
        if !newValue {
          boardPendingDeletion = nil
        }
      }
    )
  }

  private var addButton: some View {
    Button {
      openEditor(.create)
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "plus")
          .font(.system(size: 12, weight: .semibold))
        if store.boards.isEmpty {
          Text(LocalizedStringKey("pinboard_add_label"))
            .font(.system(size: 12, weight: .medium))
        }
      }
      .foregroundStyle(DockPalette.fgSecondary(colorScheme))
      .padding(.horizontal, store.boards.isEmpty ? 10 : 0)
      .frame(width: store.boards.isEmpty ? nil : 24, height: 24)
      .background(
        DockPalette.pillBackground(colorScheme),
        in: store.boards.isEmpty ? AnyShape(Capsule()) : AnyShape(Circle())
      )
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .help(Text("pinboard_add"))
    .accessibilityLabel(Text("pinboard_add"))
    .accessibilityIdentifier("pinboard-add")
    .excludeFromWindowMovableByBackground()
  }

  /// Click a tag to filter by it; click the active tag again to go back to the
  /// whole clipboard (no 「全部」 pill).
  private func select(_ board: Pinboard) {
    stripState.category = .all
    if stripState.pinboardID == board.id {
      stripState.pinboardID = nil
    } else {
      stripState.pinboardID = board.id
    }
  }

  private func openEditor(_ mode: PinboardEditorTarget.Mode) {
    appState.isEditingItem = true
    // Opening the editor is an explicit request for keyboard input (the sheet
    // needs a key window for its text field). Same transition a click on the
    // search field already does; closing it goes through the existing
    // wasKey / resignKey restore path (ISS-445 / ISS-453).
    appState.appDelegate?.panel?.becomeKeyForSearchInput()
    editorTarget = PinboardEditorTarget(mode: mode)
  }

  private func beginDelete(_ board: Pinboard) {
    // Pause the dock keyboard tap while the confirmation alert is up.
    appState.isEditingItem = true
    boardPendingDeletion = board
  }

  private func delete(_ board: Pinboard) {
    store.deleteBoard(id: board.id)
    if stripState.pinboardID == board.id {
      stripState.pinboardID = nil
    }
    boardPendingDeletion = nil
    appState.isEditingItem = false
  }
}

// MARK: - Pill

private struct PinboardPillView: View {
  let board: Pinboard
  let isActive: Bool
  let colorScheme: ColorScheme
  let onSelect: () -> Void
  let onRename: () -> Void
  let onDelete: () -> Void
  let onColorChange: (PinboardColor) -> Void

  @State private var isDropTargeted = false

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 6) {
        Circle()
          .fill(DockPalette.color(board.color.hex))
          .frame(width: 9, height: 9)
        Text(verbatim: board.name)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(isActive ? DockPalette.fgPrimary(colorScheme) : DockPalette.fgSecondary(colorScheme))
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 4)
      .background(
        isActive ? DockPalette.pillActiveBackground(colorScheme) : DockPalette.pillBackground(colorScheme),
        in: Capsule()
      )
      .overlay {
        if isActive {
          Capsule().strokeBorder(DockPalette.color(board.color.hex), lineWidth: 1.4)
        }
      }
      .overlay {
        if isDropTargeted {
          Capsule().strokeBorder(DockPalette.color(board.color.hex), lineWidth: 1.5)
        }
      }
      .scaleEffect(isActive ? 1.03 : 1)
      .shadow(
        color: isActive ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10) : .clear,
        radius: 4,
        y: 2
      )
      .animation(.spring(response: 0.24, dampingFraction: 0.84), value: isActive)
    }
    .buttonStyle(.plain)
    .help(Text(verbatim: "\(board.name) · \(board.itemIDs.count)"))
    .scaleEffect(isDropTargeted ? 1.03 : 1)
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityIdentifier("pinboard-pill-\(board.id)")
    .excludeFromWindowMovableByBackground()
    .background(
      PinboardPillMenuTarget(
        board: board,
        onRename: onRename,
        onDelete: onDelete,
        onColorChange: onColorChange
      )
    )
    .onDrop(of: [HistoryCardDrag.fingerprintType], isTargeted: $isDropTargeted) { providers in
      handleDrop(providers)
    }
  }

  /// A card dragged from the strip carries its pinboard fingerprint plus its
  /// metadata anchor; dropping it on a pill tags the card.
  private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
    let typeIdentifier = HistoryCardDrag.fingerprintType.identifier
    guard let provider = providers.first(where: {
      $0.hasItemConformingToTypeIdentifier(typeIdentifier)
    }) else {
      return false
    }
    let boardID = board.id
    provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
      guard let data,
            let raw = String(data: data, encoding: .utf8),
            let payload = HistoryCardDrag.parsePayload(raw) else {
        return
      }
      Task { @MainActor in
        PinboardStore.shared.assign(
          fingerprint: payload.fingerprint,
          anchor: payload.anchor,
          toBoard: boardID
        )
      }
    }
    return true
  }
}

// MARK: - Tag context menu (AppKit, with the 8-dot color row)

/// Pass-through AppKit overlay that opens the native tag menu on right-click
/// (or Control-click) over the pill bounds. Built with `NSMenu` so the color
/// picker can be a real horizontal row of eight dots (`NSMenuItem.view`),
/// which SwiftUI's `contextMenu` cannot render on macOS.
private struct PinboardPillMenuTarget: NSViewRepresentable {
  let board: Pinboard
  let onRename: () -> Void
  let onDelete: () -> Void
  let onColorChange: (PinboardColor) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> HostView {
    let view = HostView()
    view.coordinator = context.coordinator
    return view
  }

  func updateNSView(_ nsView: HostView, context: Context) {
    nsView.coordinator = context.coordinator
    context.coordinator.update(
      board: board,
      onRename: onRename,
      onDelete: onDelete,
      onColorChange: onColorChange
    )
  }

  static func dismantleNSView(_ nsView: HostView, coordinator: Coordinator) {
    coordinator.detach()
  }

  final class HostView: NSView {
    weak var coordinator: Coordinator?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil {
        coordinator?.attach(to: self)
      } else {
        coordinator?.detach()
      }
    }

    /// Never a hit target: clicks, hover, drags and drops keep reaching the
    /// SwiftUI pill underneath. Right-clicks are caught by the local event
    /// monitor instead.
    override func hitTest(_ point: NSPoint) -> NSView? {
      nil
    }
  }

  final class Coordinator: NSObject {
    private weak var host: NSView?
    private var monitor: Any?
    private var board: Pinboard?
    private var onRename: (() -> Void)?
    private var onDelete: (() -> Void)?
    private var onColorChange: ((PinboardColor) -> Void)?

    func update(
      board: Pinboard,
      onRename: @escaping () -> Void,
      onDelete: @escaping () -> Void,
      onColorChange: @escaping (PinboardColor) -> Void
    ) {
      self.board = board
      self.onRename = onRename
      self.onDelete = onDelete
      self.onColorChange = onColorChange
    }

    func attach(to view: NSView) {
      host = view
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(
        matching: [.rightMouseDown, .leftMouseDown],
        handler: handleEvent
      )
    }

    func detach() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
      host = nil
    }

    private func handleEvent(_ event: NSEvent) -> NSEvent? {
      guard let host, let window = host.window, event.window === window else {
        return event
      }
      if event.type == .leftMouseDown && !event.modifierFlags.contains(.control) {
        return event
      }
      let point = host.convert(event.locationInWindow, from: nil)
      guard host.bounds.contains(point) else {
        return event
      }
      showMenu(from: host)
      return nil
    }

    private func showMenu(from view: NSView) {
      guard let board else { return }
      let menu = NSMenu(title: board.name)
      menu.autoenablesItems = false

      let rename = NSMenuItem(
        title: NSLocalizedString("pinboard_rename", comment: ""),
        action: #selector(renameClicked),
        keyEquivalent: ""
      )
      rename.target = self
      rename.isEnabled = true
      menu.addItem(rename)

      let delete = NSMenuItem(
        title: NSLocalizedString("pinboard_delete_menu", comment: ""),
        action: #selector(deleteClicked),
        keyEquivalent: ""
      )
      delete.target = self
      delete.isEnabled = true
      menu.addItem(delete)

      menu.addItem(.separator())

      let dots = PinboardColorDotsView(selected: board.color) { [weak self] color in
        self?.onColorChange?(color)
      }
      dots.frame = NSRect(origin: .zero, size: PinboardColorDotsView.preferredSize)
      let dotsItem = NSMenuItem()
      dotsItem.view = dots
      menu.addItem(dotsItem)

      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
    }

    @objc private func renameClicked() {
      // Defer so the sheet is presented after menu tracking has finished.
      Task { @MainActor in
        self.onRename?()
      }
    }

    @objc private func deleteClicked() {
      // Defer so the delete confirmation is presented after menu tracking.
      Task { @MainActor in
        self.onDelete?()
      }
    }
  }
}

/// Horizontal row of the eight tag colors, drawn as a custom menu item view.
final class PinboardColorDotsView: NSView {
  static let preferredSize = NSSize(width: 8 * 22 + 20, height: 30)

  private let selected: PinboardColor
  private let onPick: (PinboardColor) -> Void
  private let dotDiameter: CGFloat = 14
  private let step: CGFloat = 22
  private let horizontalInset: CGFloat = 10

  init(selected: PinboardColor, onPick: @escaping (PinboardColor) -> Void) {
    self.selected = selected
    self.onPick = onPick
    super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    for (index, color) in PinboardColor.allCases.enumerated() {
      let centerX = horizontalInset + dotDiameter / 2 + CGFloat(index) * step
      let rect = NSRect(
        x: centerX - dotDiameter / 2,
        y: bounds.midY - dotDiameter / 2,
        width: dotDiameter,
        height: dotDiameter
      )
      color.nsColor.setFill()
      NSBezierPath(ovalIn: rect).fill()
      if color == selected {
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -2.5, dy: -2.5))
        ring.lineWidth = 1.5
        NSColor.labelColor.withAlphaComponent(0.55).setStroke()
        ring.stroke()
      }
    }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let index = Int((point.x - horizontalInset) / step)
    let colors = PinboardColor.allCases
    guard index >= 0, index < colors.count else { return }
    onPick(colors[index])
    enclosingMenuItem?.menu?.cancelTracking()
  }
}

// MARK: - Create / rename sheet

struct PinboardEditorView: View {
  @Environment(\.dismiss) private var dismiss

  let target: PinboardEditorTarget
  let store: PinboardStore

  @State private var name: String
  @State private var color: PinboardColor
  @FocusState private var nameFocused: Bool

  init(target: PinboardEditorTarget, store: PinboardStore) {
    self.target = target
    self.store = store
    switch target.mode {
    case .create:
      _name = State(initialValue: "")
      _color = State(initialValue: .red)
    case let .edit(_, currentName, currentColor):
      _name = State(initialValue: currentName)
      _color = State(initialValue: currentColor)
    }
  }

  private var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isCreate: Bool {
    if case .create = target.mode {
      return true
    }
    return false
  }

  /// A duplicate name (trimmed, case-insensitive) blocks saving; keeping the
  /// tag's own name while only changing its color is not a conflict.
  private var hasDuplicateName: Bool {
    switch target.mode {
    case .create:
      return store.isDuplicateName(trimmedName)
    case let .edit(id, _, _):
      return store.isDuplicateName(trimmedName, excludingBoardID: id)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(LocalizedStringKey(isCreate ? "pinboard_new_title" : "pinboard_rename_title"))
        .font(.system(size: 15, weight: .semibold))

      TextField("pinboard_name_placeholder", text: $name)
        .textFieldStyle(.roundedBorder)
        .focused($nameFocused)
        .onSubmit(save)

      if hasDuplicateName {
        Text(LocalizedStringKey("pinboard_duplicate_name"))
          .font(.system(size: 11))
          .foregroundStyle(.red)
      }

      // Both creating and editing a tag pick a color; an existing tag keeps
      // its current color unless another one is chosen.
      VStack(alignment: .leading, spacing: 8) {
        Text("pinboard_color_title")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
        HStack(spacing: 10) {
          ForEach(PinboardColor.allCases) { option in
            Button {
              color = option
            } label: {
              Circle()
                .fill(Color(nsColor: option.nsColor))
                .frame(width: 20, height: 20)
                .overlay {
                  if option == color {
                    Circle()
                      .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5)
                      .padding(-3)
                  }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(option.titleKey)))
            .accessibilityAddTraits(option == color ? .isSelected : [])
          }
        }
      }

      HStack {
        Spacer()
        Button(LocalizedStringKey("pinboard_cancel"), role: .cancel) {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button(LocalizedStringKey(isCreate ? "pinboard_create" : "pinboard_save")) {
          save()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(trimmedName.isEmpty || hasDuplicateName)
      }
    }
    .padding(18)
    .frame(width: 320)
    .onAppear {
      nameFocused = true
    }
  }

  private func save() {
    guard !trimmedName.isEmpty, !hasDuplicateName else { return }
    switch target.mode {
    case .create:
      store.addBoard(name: trimmedName, color: color)
    case let .edit(id, _, _):
      store.updateBoard(id: id, name: trimmedName, color: color)
    }
    dismiss()
  }
}

import Foundation

/// Undo and redo over whole values. Dragging a slider makes hundreds of changes but one entry.
struct History<State: Equatable> {
    struct Entry { let label: String; let state: State }

    private(set) var undoStack: [Entry] = []
    private(set) var redoStack: [Entry] = []
    private var pending: Entry?
    let limit: Int

    init(limit: Int = 100) { self.limit = limit }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Call with the state as it was before a gesture. Repeat calls during one gesture are ignored.
    mutating func begin(_ label: String, from state: State) {
        if pending == nil { pending = Entry(label: label, state: state) }
    }

    /// Call when the gesture ends. Records nothing if the value came back to where it started.
    mutating func commit(to state: State) {
        guard let entry = pending else { return }
        pending = nil
        guard entry.state != state else { return }
        undoStack.append(entry)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack = []
    }

    mutating func undo(from current: State) -> State? {
        commit(to: current)
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(Entry(label: entry.label, state: current))
        return entry.state
    }

    mutating func redo(from current: State) -> State? {
        commit(to: current)
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(Entry(label: entry.label, state: current))
        return entry.state
    }
}

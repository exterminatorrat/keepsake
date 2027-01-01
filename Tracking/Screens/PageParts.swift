import SwiftUI

extension EnvironmentValues {
    /// Goes to a page from anywhere, on whichever stack is showing.
    @Entry var openRoute: @MainActor (Route) -> Void = { _ in }
    /// Back to the map, with this group on it, or the first one that is left.
    @Entry var showGroup: @MainActor (SharingGroup.ID?) -> Void = { _ in }
    /// Sharing needs a recording. This starts one, with the questions iOS asks for it.
    @Entry var startRecording: @MainActor () -> Void = {}
}

extension GroupProblem {
    /// What to say about anything that was thrown.
    init(any error: any Error) { self = error as? GroupProblem ?? .failed }
}

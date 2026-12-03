import SwiftUI
import DueCore

/// Shown once, on first launch: what to type, and the two things that need setting up.
struct WelcomeView: View {
    @Environment(AppModel.self) private var m
    private let examples = ["coffee w/ priya fri 3pm at blue bottle", "pset due friday 11:59pm", "gym every tuesday 6pm", "keep in mind: renew passport"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Due").font(.system(size: 30, weight: .bold)).tracking(-0.6)
                Text("Type a task the way you would write it. Due files it, puts anything with a date on your calendar, and asks only when it is unsure.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Try one").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                ForEach(examples, id: \.self) { ex in
                    Button { m.fill(ex); m.finishWelcome() } label: {
                        Text(ex).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading).background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(Pressable()).foregroundStyle(Theme.ink)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Set up").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                step("key", m.config.apiKey.isEmpty ? "Add the course API key in Settings" : "API key is set", done: !m.config.apiKey.isEmpty) { m.finishWelcome(); m.showSettings = true }
                step("calendar", m.eventKit.hasAccess ? "Calendar access is on" : "Allow calendar access so dated items appear in Calendar", done: m.eventKit.hasAccess) {
                    Task { _ = await m.eventKit.requestAccess(); m.refreshCalendarStatus() }
                }
            }
            #if os(macOS)
            Text("From any app, press Control-Option-Space to add something.").font(.footnote).foregroundStyle(.secondary)
            #endif
            HStack { Spacer(); Button("Get started") { m.finishWelcome() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .interactiveDismissDisabled(false)
        .onDisappear { UserDefaults.standard.set(true, forKey: "didWelcome") }
    }

    private func step(_ icon: String, _ text: String, done: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : (icon == "key" ? "key" : "calendar")).foregroundStyle(done ? Theme.ok : Theme.ink)
                Text(text).font(.system(size: 13)).foregroundStyle(Theme.ink)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).disabled(done)
    }
}

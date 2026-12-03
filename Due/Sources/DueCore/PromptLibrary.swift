import Foundation

/// Named prompt variants for the evaluation. "base" is what the app ships unless a variant wins.
public enum PromptLibrary {
    private static let eventOld = "- event: true if the user attends something at that time (meeting, class, interview, call, appointment, dinner). False for deadlines, tasks and notes."
    private static let eventNew = "- event: true if the user attends or does something with other people or at a set place (meeting, class, interview, call, appointment, coffee chat, lunch, dinner, study group, hangout). False for deadlines, solo tasks and notes."

    public static func text(_ name: String) -> String? {
        let base = Parser.basePrompt
        switch name {
        case "base": return base
        case "events": return base.replacingOccurrences(of: eventOld, with: eventNew)
        case "short": return shortPrompt
        case "short_events": return shortPrompt.replacingOccurrences(of: "event: true if the user attends something at that time (meeting, class, interview, call, appointment, dinner)", with: "event: true if the user meets or does something with other people or at a set place (meeting, class, interview, call, coffee chat, lunch, dinner, study group)")
        default: return nil
        }
    }

    public static let names = ["base", "events", "short", "short_events"]

    /// About half the tokens of the base prompt: fewer rules in prose, one example per kind.
    static let shortPrompt = """
    Turn one line from a student's to-do app into JSON.
    - title: short, without date, time or reminder words.
    - category: CS2680 (course work), Recruiting (jobs and internships: applications, resumes, interviews and interview prep, career fairs, networking, recommendation letters), Personal (everything else). Follow past corrections.
    - kind: timed (a clock time is stated or clear), date_only (a date without a time), ongoing (no date; a note to keep in view). An event you attend with no date is timed with null phrases.
    - event: true if the user attends something at that time (meeting, class, interview, call, appointment, dinner). False for deadlines, tasks, notes.
    - date_phrase, time_phrase: exact words copied from the input, else null. Never compute a date.
    - duration_min: only if stated. reminders_min: only if asked, in minutes before. ambiguous: true if the date or time has two readings.
    - nudge (ongoing only): weekly if it should repeat or the text says every/recurring, monthly for slow items, else pinned; null otherwise.
    Example: "dentist dec 12 3:30pm" -> {"title":"Dentist","category":"Personal","kind":"timed","event":true,"date_phrase":"dec 12","time_phrase":"3:30pm","duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":null}
    """
}

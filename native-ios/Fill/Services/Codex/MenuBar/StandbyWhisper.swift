#if os(macOS)
import Foundation

/// Quiet, human-toned standby line for the menu bar popover when all Agents are idle.
/// Reacts gently to time of day and recent rhythm without clichés or extra UI panels.
enum StandbyWhisper {
    static func line(at now: Date = Date(), remaining: Double?, hadRecentActivity: Bool, english: Bool = AppLocalization.isEnglish()) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let minute = Calendar.current.component(.minute, from: now)
        let minutesOfDay = hour * 60 + minute

        if let remaining, remaining.isFinite, remaining <= 15 {
            return english
                ? "Vessel nearly dry. Quiet till the tide returns."
                : "盏将见底，静候回流，可先切个号。"
        }

        if minutesOfDay >= 23 * 60 + 30 || minutesOfDay < 5 * 60 {
            if hadRecentActivity {
                return english
                    ? "Wrapped up plenty tonight. Rest easy while quotas refill."
                    : "今晚收工了不少，满盏有数，早点歇着。"
            }
            return english
                ? "Measured to the rim, quiet till reset."
                : "满盏有数，静候回流。"
        }

        if minutesOfDay < 9 * 60 {
            return english
                ? "Good morning. Measured to the rim, ready whenever you start."
                : "早安，满盏有数，随时可以开工。"
        }

        if minutesOfDay < 12 * 60 + 30 {
            if let remaining, remaining >= 85 {
                return english
                    ? "Measured to the rim. Plenty of room to let Agents run."
                    : "满盏有数，放心交给 Agent 跑起来。"
            }
            return english
                ? "Measured to the rim, quiet till reset."
                : "满盏有数，静候回流。"
        }

        if minutesOfDay < 14 * 60 + 30 {
            return english
                ? "Midday breather. The tea is still warm."
                : "午后缓一缓，茶还温着。"
        }

        if minutesOfDay < 19 * 60 {
            if hadRecentActivity {
                return english
                    ? "Just wrapped a busy stretch. Surface is calm again."
                    : "刚才一阵忙活，水面又归于平静了。"
            }
            return english
                ? "Quiet on the desk. Start any Agent and progress will appear."
                : "桌面安静待命中，有新任务会自动浮出来。"
        }

        return english
            ? "Unwinding this evening. Quotas and progress are covered."
            : "晚间放慢点节奏，进度和额度我替你看着。"
    }
}
#endif

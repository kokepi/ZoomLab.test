import UserNotifications

/// 作成が終わったら（裏で続けていても）ローカル通知でお知らせする。
/// 許可を求めるのは作成中の画面の案内からだけ。決まっていれば（許可・拒否どちらでも）案内は出さない。
enum DoneNotice {
    /// まだ許可も拒否も決まっていないか（作成中に案内を出すかの判断）
    static func undecided() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// 許可されていなければ何も出ない（アプリを開いているときも iOS が出さないので、画面の表示と重ならない）
    static func post(_ body: String) {
        let c = UNMutableNotificationContent()
        c.title = "ZoomLab"
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

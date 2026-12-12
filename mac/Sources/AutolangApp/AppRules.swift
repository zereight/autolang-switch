import Foundation

/// 처음부터 꺼 두는 앱. 단축키로 쓰는 키가 많거나(그림, 영상, 음악, 게임) 키 입력을 다른 컴퓨터로 넘기는 앱(원격, 가상 머신)임.
/// 메뉴에서 앱마다 다시 켤 수 있음.
enum AppRules {
    /// App Store 분류 (Info.plist의 LSApplicationCategoryType)
    static let categories: [String: String] = [
        "public.app-category.graphics-design": "그림",
        "public.app-category.photography": "사진",
        "public.app-category.video": "영상",
        "public.app-category.music": "음악",
    ]
    /// 분류가 없는 원격 접속, 가상 머신 앱 (번들 ID 앞부분)
    static let remotePrefixes = [
        "com.microsoft.rdc", "com.apple.ScreenSharing", "com.teamviewer", "com.anydesk", "com.realvnc",
        "com.parallels", "com.vmware.fusion", "com.utmapp", "com.citrix", "com.p5sys.jump", "com.osxvnc",
    ]

    /// 분류로는 꺼지지만 글을 많이 치는 앱 (Zoom은 "영상" 분류지만 채팅을 씀)
    static let typingApps: Set<String> = ["us.zoom.xos"]

    private static var cache: [String: String?] = [:]

    /// 기본으로 꺼 두는 이유. 해당하지 않으면 nil
    static func defaultOffReason(bundleID: String, url: URL?) -> String? {
        if let hit = cache[bundleID] { return hit }
        var reason: String?
        if typingApps.contains(bundleID) {
            reason = nil
        } else if remotePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
            reason = "원격·가상 머신"
        } else if let url, let category = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String {
            reason = categories[category] ?? (category.hasSuffix("games") ? "게임" : nil)
        }
        cache[bundleID] = reason
        return reason
    }
}

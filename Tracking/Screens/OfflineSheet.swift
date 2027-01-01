import SwiftUI

/// Over the map while there is no connection. The map stays, and says how old it is.
struct OfflineSheet: View {
    let lastRefresh: Date?
    let now: Date
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 9) {
                Icon("wifi", 30, Color(hex: 0x5A6577)).frame(width: 68, height: 68).background(Color(hex: 0xEAEEF2), in: .circle)
                    .overlay(alignment: .bottomTrailing) {
                        Icon("cross", 13, .white).frame(width: 20, height: 20).background(Color(hex: 0xA93142), in: .circle).offset(x: -1)
                    }
                Text("You’re offline").inter(21, 680, line: 26, tracking: -0.38)
                Text("You can see the cached map. People’s locations won’t update until you reconnect.")
                    .inter(14, 500, Color(hex: 0x5A6577), line: 21, tracking: -0.25, wraps: true)
                    .multilineTextAlignment(.center).frame(width: 322)
            }
            .padding(.top, 30)
            VStack(spacing: 8) {
                Button(action: retry) {
                    HStack(spacing: 10) {
                        Icon("retry", 19, .white)
                        Text("Retry").inter(15, 650, .white, tracking: -0.27)
                    }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.teal, in: .rect(cornerRadius: 16, style: .circular))
                }
                .buttonStyle(PressStyle())
                if let lastRefresh {
                    HStack(spacing: 10) {
                        Icon("refreshed", 22)
                        Text("Map last refreshed").inter(13, 580, line: 18, tracking: -0.23)
                        Spacer()
                        Text(RecordingStatus.age(lastRefresh, now: now)).inter(12, 500, Color(hex: 0x5A6577), tracking: -0.22)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .background(Color(hex: 0xEBEEF2), in: .rect(cornerRadius: 16, style: .circular))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

import SwiftUI

struct TroubleshootingView: View {
    var body: some View {
        ContentUnavailableView("暂无修复工具", systemImage: "wrench.and.screwdriver")
            .navigationTitle("疑难杂症")
    }
}

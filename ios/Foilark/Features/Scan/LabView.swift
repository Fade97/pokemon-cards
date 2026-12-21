// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Recognition lab (`ui/lab/LabScreen.kt`, route `lab`): live camera recognition with every intermediate result, a
/// photo from the library, and the real-photo evaluation of a labelled folder (Android `RealPhotoTest`). Only the debug
/// build links to it (`ScanView`); its code is in `Features/Lab/`.
struct LabView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        #if DEBUG
        lab
        #else
        // Release builds (TestFlight) have no lab, even through a restored route.
        ScanView()
        #endif
    }

    private var lab: some View {
        let manager = container?.packManager
        return LabHost(
            loader: { [weak manager] in
                guard let manager else { throw LabEngineError.noPacks }
                return try await manager.loadLabEngine()
            },
            packsKey: manager?.installedKey,
            onBack: { router?.popBack() }
        )
        // The packs arrive after the first frame: a lab built for the old ones starts over.
        .id(manager.map { ObjectIdentifier($0) })
    }
}

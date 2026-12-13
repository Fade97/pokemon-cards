// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

extension CollectionSheet {
    /// The binder screen's edit sheet (c10's shared collection sheet in rename mode): name, description, the cover
    /// picker (#172) and Delete, for what `CollectionDetailScreen` asks with a `CollectionEditRequest`.
    @MainActor
    init(request: CollectionEditRequest) {
        let cover = request.coverChoices.isEmpty ? nil : CollectionCoverChoices(
            automatic: request.automaticCover,
            choices: request.coverChoices,
            selectedUuid: request.cover.flatMap { $0.picked ? $0.copy.copy.uuid : nil },
            photos: request.photos
        )
        let onSave = request.onSave
        let onDelete = request.onDelete
        let onDismiss = request.onDismiss
        self.init(
            mode: .rename(request.collection, cover: cover),
            takenNames: request.takenNames,
            onDismiss: { MainActor.assumeIsolated { onDismiss() } },
            onSave: { name, description, coverUuid in MainActor.assumeIsolated { onSave(name, description, coverUuid) } },
            onDelete: { MainActor.assumeIsolated { onDelete() } }
        )
    }
}

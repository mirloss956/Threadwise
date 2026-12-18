import SwiftUI

struct EditGarmentView: View {
    let garment: Garment

    var body: some View {
        GarmentForm(title: "編輯衣物", uid: garment.ownerUID, garment: garment)
    }
}

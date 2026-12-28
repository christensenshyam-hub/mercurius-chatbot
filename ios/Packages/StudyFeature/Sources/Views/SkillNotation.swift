import DesignSystem
import PersistenceKit

/// A skill's name on screen: a model wrote it, so it goes through the app's
/// one notation rule ("N2" is drawn "N₂"). The bank keeps it as it came.
extension StudySkill {
    var shownName: String { NotationText.display(displayName) }
}

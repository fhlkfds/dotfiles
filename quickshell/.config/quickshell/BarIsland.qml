import QtQuick

// One black capsule on the bar. The bar itself paints nothing, so an island is
// the only background any bar module ever sits on -- modules stay transparent
// and let this shape carry the contrast.
//
// Children are declared directly and land in the internal Row:
//
//   BarIsland {
//     NetworkIcon {}
//     AudioIcon {}
//   }
//
// Modules are as tall as the bar and poke out above and below the capsule. That
// is what makes a click on the very top row of the screen land.
//
// Sized to its content, so an island shrinks when a module hides itself (the
// battery on a desktop, the VM icon when the container is down).
Rectangle {
  id: root
  default property alias modules: layout.data

  // Empty means zero wide, not `visible: false`: children of a hidden item count
  // as zero wide too, so an island whose modules load late would never return.
  // Row skips a zero-wide item, spacing included.
  implicitWidth: layout.implicitWidth > 0
    ? layout.implicitWidth + Theme.barIslandPadding * 2 : 0
  implicitHeight: Theme.barIslandHeight

  // Stadium shape, not Theme.hyprRounding: the capsule is the point of the
  // design, and a theme that sets rounding to 4 would flatten it into the slab
  // the bar used to be.
  radius: height / 2
  color: Theme.bgDeep

  Row {
    id: layout
    anchors.centerIn: parent
  }
}

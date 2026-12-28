import QtQml

// Stand-in for Quickshell's Singleton root: a plain object that adopts children.
QtObject {
  default property list<QtObject> data
}

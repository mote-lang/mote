import lib/tools;

public struct Size { int w; int h; }

public Size wrong() { return Size { w: secret(), h: 1 }; }      //! unknown-function

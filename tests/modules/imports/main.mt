import lib/a;
import lib/none;                                                //! unknown-module
import other/a;                                                 //! repeated-name
import std;                                                     //! bad-import
import std/missing;                                             //! unknown-module
import Lib/b;                                                   //! bad-import
import libB/b;                                                  //! bad-import
import java.util.List;                                          //! bad-import
import "lib/a";                                                 //! bad-import
import ../lib/a;                                                //! bad-import

void main() { }

import lib/b;                                                   //! late-import

public public void twice() { }                                  //! habit-modifier

struct S { public int x; }                                      //! habit-modifier

void unknown() { nothing.Item x = 1; }                          //! unknown-module

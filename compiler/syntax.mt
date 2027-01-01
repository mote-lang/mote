// The syntax tree, which the parser makes and everything after it reads.

// keep what they find out in lists of their own. -1 means that there is none.

public struct TypeNode {
    String prefix;              // as written before the `.`, or empty
    String name;
    long at;
    int first;                  // the types inside `<` and `>`
    int second;
}

public struct Expr {
    String kind;                // literal, name, call, struct, case, list, field, index, try, unary, binary
    String op;                  // of a unary or binary expression, or the kind of token of a literal
    long at;
    String text;                // a name, or a literal as in the source
    String prefix;              // of a call, struct or case: as written before the `.`, or empty
    String owner;               // the enum of a case, if it was written
    int left;
    int right;
    List<Item> items;
    int depth;
    int callee;                 // the function that it means, if its name does not say it, or -1
}

public struct Item {                   // an argument, a field with its value, or a list item
    String mark;                // empty, `ref`, `mut ref` or `mut`
    long at;
    String name;                // struct fields only
    int value;
}

public struct Name { String text; long at; }

public struct Stmt {
    String kind;                // declare, assign, expr, if, while, each, count, switch, return, break, continue
    String op;                  // of an assignment, or of the last part of a counting loop
    String mark;
    long at;
    int type;
    String name;
    int target;
    int value;
    int condition;
    int step;                   // -1 for `++` and `--`
    List<Stmt> body;
    List<Arm> arms;             // of a `switch`, or the parts of an `if`
}

public struct Arm {
    String kind;                // case, literal, default; and in an `if`: if, else
    long at;
    boolean negative;           // `case -1`
    String text;
    List<Name> names;
    int condition;
    List<Stmt> body;
}

public struct Param {                  // also a struct field, or a value carried by an enum case
    String mark;                // or `function`
    long at;
    int type;                   // of a function: what it returns
    String name;
    int decl;                   // of a function: the declaration with its parameters, or -1
}

public struct Contract {
    boolean ensures_;
    long at;
    String only_case;           // `ensures case Some(i) -> ...`; empty if absent
    List<Name> names;
    int value;
}

public struct EnumCase { long at; String name; List<Param> values; }

public struct TypeParam { long at; String name; boolean key; }      // `T` or `key T` after the name of a function

public struct Decl {
    String kind;                // struct, enum, function; or parameter, for a function that is given to another
    boolean public_;            // other files can use it
    long at;
    String name;
    List<TypeParam> type_params;
    List<Param> params;         // or fields
    List<EnumCase> cases;
    int result;
    List<Contract> contracts;
    List<Stmt> body;
    int first_expr;             // its expressions and types are those from `first` up to, but without, `end`
    int end_expr;
    int first_type;
    int end_type;
    int parent;                 // of a parameter: the function that it is given to
}

public struct Import { long at; String path; String name; }        // `shop/prices` is used as `prices`

public struct Tree {
    List<String> paths;         // of each file, such as `shop/prices`. The first is empty: the program itself
    List<Import> imports;
    List<Decl> decls;
    List<Expr> exprs;
    List<TypeNode> types;
    List<int> calls;            // every call in the program, so checks need not walk the tree
}

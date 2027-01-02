// A small web server. It may listen only if you allow it:
//
//     mote run --allow listen:8080 server.mt
//
// Then open http://localhost:8080/ or http://localhost:8080/upper?text=hello in a browser. Control-C stops it.

import std/http;
import std/strings;

struct State { int visits; }

http.Response answer(mut ref State state, ref http.Request request) {
    if (request.path == "/") {
        state.visits += 1;
        return http.text(200, "visit " + toString(state.visits) + "\n");
    }
    if (request.path == "/upper") {
        String text = orElse(http.parameter(ref request, "text"), "nothing");
        return http.text(200, strings.upper(ref text) + "\n");
    }
    return http.text(404, "nothing here\n");
}

Result<void> main() {
    mut State state = State { visits: 0 };
    return http.serve(8080, mut ref state, answer);
}

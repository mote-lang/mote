// A small web server. It watches all connections at once, and answers each request when it is complete. Only one
// answer is worked out at a time. Each connection is closed after its answer.
//
// The program can only listen if whoever starts it allows that: `mote run --allow listen:8080 server.mt` for this
// computer alone, or `--allow listen-public:8080` for everyone who can reach it.

import std/strings;

// `path` and `query` are the parts before and after `?`. In `path`, codes such as `%20` are already replaced. The
// names of the headers have small letters only.
public struct Request {
    String method;
    String path;
    String query;
    Map<String, String> headers;
    List<byte> body;
}

public struct Response {
    int status;
    Map<String, String> headers;
    List<byte> body;
}

// Waits for requests and lets `answer` make the response to each. It can read and change `state`, which is kept between
// requests. Two answers never run at the same time. `serve` returns only if it cannot go on.
public Result<void> serve<S>(int port, mut ref S state, Response answer(mut ref S state, ref Request request)) {
    int listener = netListen(port)?;
    mut List<Connection> all = [];
    mut boolean trouble = false;            // the system could give no more connections
    while (true) {
        boolean open = all.length < mostConnections() && !trouble;
        mut List<int> wanted = [];
        for (ref Connection c : all) {
            mut int writing = 0;
            if (c.stage == Stage.Answering) { writing = 1; }
            add(mut ref wanted, c.socket * 2 + writing);
        }
        if (open) { add(mut ref wanted, listener * 2); }
        mut int patience = 1000;
        if (trouble) { patience = 100; }
        if (all.length == 0 && open) { patience = -1; }
        List<int> ready = netReady(ref wanted, patience)?;
        trouble = false;
        int count = all.length;
        for (int i : ready) {
            if (i == count) {
                trouble = takeNew(listener, mut ref all);
                continue;
            }
            if (all[i].stage == Stage.Answering) {
                sendMore(mut ref all[i]);
                continue;
            }
            long held = heldBytes(ref all);
            if (readMore(mut ref all[i], held)) {
                if (waitingBytes(ref all) > mostWaiting()) {
                    refuse(mut ref all[i], 503);
                    continue;
                }
                Response response = answer(mut ref state, ref all[i].request);
                begin(mut ref all[i], ref response);
            }
        }
        closeOld(mut ref all);
    }
    return Ok();
}

public Response text(int status, ref String body) { return page(status, "text/plain; charset=utf-8", ref body); }
public Response html(int status, ref String body) { return page(status, "text/html; charset=utf-8", ref body); }
public Response json(int status, ref String body) { return page(status, "application/json", ref body); }

Response page(int status, ref String type, ref String body) {
    mut Map<String, String> headers = Map {};
    put(mut ref headers, "content-type", copy(ref type));
    return Response { status: status, headers: headers, body: toBytes(ref body) };
}

// The value of `name` in the query, such as "pen" for `item` in `?item=pen&count=2`.
public Option<String> parameter(ref Request request, ref String name) {
    for (ref String part : split(ref request.query, "&")) {
        mut String key = copy(ref part);
        mut String value = "";
        switch (find(ref part, "=")) {
            case Some(at) -> {
                key = slice(ref part, 0, at);
                value = slice(ref part, at + 1, countChars(ref part));
            }
            case None -> { }
        }
        switch (decoded(ref key, true)) {
            case Some(found) -> { if (found == name) { return decoded(ref value, true); } }
            case None -> { }
        }
    }
    return None;
}

// ---- Connections ----

// Head: its first lines are still coming. Body: the rest is. Answering: the response is being sent. Leaving: a wrong
// request was answered, and what still comes is thrown away, so that the answer is not lost. Done: it can be closed.
enum Stage { Head, Body, Answering, Leaving, Done }

struct Connection {
    int socket;
    Stage stage;
    long since;                             // when this stage began, in milliseconds
    List<byte> head;
    Request request;
    int size;                               // of the whole body
    List<byte> out;
    int sent;
    boolean wrong;
}

int mostConnections() { return 1000; }
int mostHead() { return 16384; }
int mostBody() { return 1048576; }
long mostHeld() { return 16777216; }        // for the bodies of all requests together
long mostWaiting() { return 67108864; }     // for all responses that are not sent yet; one more can go beyond it

// How long a stage may take, in milliseconds.
long patienceFor(ref Connection c) {
    if (c.stage == Stage.Head) { return 10_000; }
    if (c.stage == Stage.Leaving) { return 2_000; }
    return 60_000 + toLong(c.out.length) / 16;         // a large response may take longer: at least 16 KB a second
}

// Takes the connections that wait. Returns whether the system had trouble.
boolean takeNew(int listener, mut ref List<Connection> all) {
    for (int i = 0; i < 64 && all.length < mostConnections(); i++) {
        switch (netAccept(listener)) {
            case Some(socket) -> {
                if (socket < 0) { return true; }
                add(mut ref all, Connection {
                    socket: socket, stage: Stage.Head, since: netTime(), head: [],
                    request: Request { method: "GET", path: "", query: "", headers: Map {}, body: [] },
                    size: 0, out: [], sent: 0, wrong: false
                });
            }
            case None -> { return false; }
        }
    }
    return false;
}

void enter(mut ref Connection c, Stage stage) {
    c.stage = stage;
    c.since = netTime();
}

void closeOld(mut ref List<Connection> all) {
    if (all.length == 0) { return; }
    long now = netTime();
    for (int i = all.length - 1; i >= 0; i--) {
        if (now < all[i].since) { all[i].since = now; }     // somebody changed the clock
        if (all[i].stage == Stage.Done || now - all[i].since > patienceFor(ref all[i])) {
            netClose(all[i].socket);
            swap(mut ref all, i, all.length - 1);
            removeLast(mut ref all);
        }
    }
}

long heldBytes(ref List<Connection> all) {
    mut long sum = 0;
    for (ref Connection c : all) { if (c.stage == Stage.Body) { sum += c.size; } }
    return sum;
}

long waitingBytes(ref List<Connection> all) {
    mut long sum = 0;
    for (ref Connection c : all) { sum += c.out.length; }
    return sum;
}

// ---- Reading a request ----

// Reads what has come. Returns whether the request is complete now.
boolean readMore(mut ref Connection c, long held) {
    switch (netRead(c.socket, 65536)) {
        case Some(more) -> {
            if (more.length == 0) {
                enter(mut ref c, Stage.Done);
                return false;
            }
            if (c.stage == Stage.Body) { return addBody(mut ref c, ref more, 0); }
            if (c.stage == Stage.Head) { return addHead(mut ref c, ref more, held); }
        }
        case None -> { }
    }
    return false;
}

boolean addBody(mut ref Connection c, ref List<byte> more, int from) {
    for (int i = from; i < more.length && c.request.body.length < c.size; i++) { add(mut ref c.request.body, more[i]); }
    return c.request.body.length == c.size;
}

// The head ends with an empty line.
boolean addHead(mut ref Connection c, ref List<byte> more, long held) {
    for (int i = 0; i < more.length; i++) {
        add(mut ref c.head, more[i]);
        int n = c.head.length;
        if (n > mostHead()) { return refuse(mut ref c, 431); }
        if (more[i] == 10 && n >= 4 && c.head[n - 2] == 13 && c.head[n - 3] == 10 && c.head[n - 4] == 13) {
            switch (readHead(ref c.head)) {
                case Good(request, size) -> {
                    c.request = request;
                    c.size = size;
                }
                case Wrong(status) -> { return refuse(mut ref c, status); }
            }
            c.head = [];
            if (held + c.size > mostHeld()) { return refuse(mut ref c, 503); }
            enter(mut ref c, Stage.Body);
            if (addBody(mut ref c, ref more, i + 1)) { return true; }
            String expect = strings.lower(orElse(get(ref c.request.headers, "expect"), ""));
            if (expect == "100-continue") { netWrite(c.socket, toBytes("HTTP/1.1 100 Continue\r\n\r\n"), 0); }
            return false;
        }
    }
    return false;
}

// Answers a request that is wrong, without the program.
boolean refuse(mut ref Connection c, int status) {
    c.wrong = true;
    c.request.method = "GET";
    c.request.body = [];
    Response response = text(status, reason(status) + "\n");
    begin(mut ref c, ref response);
    return false;
}

enum Head { Good(Request request, int size), Wrong(int status) }

Head readHead(ref List<byte> head) {
    mut String all = "";
    switch (fromBytes(ref head)) {
        case Ok(found) -> { all = found; }
        case Fail(message) -> { return Head.Wrong(400); }
    }
    List<String> lines = split(ref all, "\r\n");        // the last two are empty
    List<String> words = split(ref lines[0], " ");
    if (words.length != 3 || words[0] == "" || slice(words[1] + " ", 0, 1) != "/") { return Head.Wrong(400); }
    if (words[2] != "HTTP/1.1" && words[2] != "HTTP/1.0") { return Head.Wrong(505); }
    mut Map<String, String> headers = Map {};
    for (int i = 1; i < lines.length - 2; i++) {
        switch (find(ref lines[i], ":")) {
            case Some(at) -> {
                String name = strings.lower(slice(ref lines[i], 0, at));
                String value = trim(slice(ref lines[i], at + 1, countChars(ref lines[i])));
                // Programs could disagree on what these mean, and a hostile request would use that.
                if (!isName(ref name) || !isLine(ref value)) { return Head.Wrong(400); }
                if (has(ref headers, ref name) && (name == "content-length" || name == "host")) { return Head.Wrong(400); }
                switch (mut ref headers[name]) {
                    case Some(earlier) -> { earlier += ", " + value; }
                    case None -> { put(mut ref headers, copy(ref name), copy(ref value)); }
                }
            }
            case None -> { return Head.Wrong(400); }
        }
    }
    if (has(ref headers, "transfer-encoding")) { return Head.Wrong(501); }
    String length = orElse(get(ref headers, "content-length"), "0");
    for (byte b : toBytes(ref length)) { if (b < 48 || b > 57) { return Head.Wrong(400); } }
    if (length == "") { return Head.Wrong(400); }
    if (countBytes(ref length) > 9) { return Head.Wrong(413); }
    int size = orElse(number(ref length), 0);
    if (size > mostBody()) { return Head.Wrong(413); }
    mut String path = copy(ref words[1]);
    mut String query = "";
    switch (find(ref words[1], "?")) {
        case Some(at) -> {
            path = slice(ref words[1], 0, at);
            query = slice(ref words[1], at + 1, countChars(ref words[1]));
        }
        case None -> { }
    }
    switch (decoded(ref path, false)) {
        case Some(plain) -> {
            return Head.Good(Request {
                method: copy(ref words[0]), path: plain, query: query, headers: headers, body: []
            }, size);
        }
        case None -> { return Head.Wrong(400); }
    }
}

Option<int> number(ref String digits) {
    switch (parseInt(ref digits)) {
        case Ok(n) -> { return Some(n); }
        case Fail(message) -> { return None; }
    }
}

// Replaces `%20` and the like, and `+` by a space if `plus` says so. None if the result is not text.
Option<String> decoded(ref String s, boolean plus) {
    List<byte> bytes = toBytes(ref s);
    mut List<byte> out = [];
    mut int i = 0;
    while (i < bytes.length) {
        mut int b = toInt(bytes[i]);
        if (plus && b == 43) { b = 32; }
        if (b == 37) {
            if (i + 2 >= bytes.length) { return None; }
            int high = digit(bytes[i + 1]);
            int low = digit(bytes[i + 2]);
            if (high < 0 || low < 0 || high + low == 0) { return None; }
            b = high * 16 + low;
            i += 2;
        }
        add(mut ref out, toByte(b));
        i += 1;
    }
    switch (fromBytes(ref out)) {
        case Ok(plain) -> { return Some(plain); }
        case Fail(message) -> { return None; }
    }
}

// The value of a digit from 0 to f, or -1.
int digit(byte b) {
    if (b >= 48 && b <= 57) { return b - 48; }
    if (b >= 65 && b <= 70) { return b - 55; }
    if (b >= 97 && b <= 102) { return b - 87; }
    return -1;
}

// ---- Sending a response ----

// The name of a header has only letters, digits and a few signs.
boolean isName(ref String s) {
    for (byte b : toBytes(ref s)) {
        boolean letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57);
        if (!letter && b != 45 && b != 95 && b != 46) { return false; }
    }
    return s != "";
}

// The value of a header is one line, so that nobody can add headers of their own with it.
boolean isLine(ref String s) {
    for (byte b : toBytes(ref s)) { if ((b < 32 && b != 9) || b == 127) { return false; } }
    return true;
}

// The response as it is sent.
List<byte> written(ref Response response, boolean with_body) {
    mut String head = "HTTP/1.1 " + toString(response.status) + " " + reason(response.status) + "\r\n";
    mut boolean good = response.status >= 200 && response.status <= 599;
    for (ref String name : keys(ref response.headers)) {
        String value = orElse(get(ref response.headers, ref name), "");
        String small = strings.lower(ref name);
        if (!isName(ref name) || !isLine(ref value)) { good = false; }
        if (small == "content-length" || small == "connection" || small == "transfer-encoding") { continue; }   // these are ours
        head += name + ": " + value + "\r\n";
    }
    if (!good) {
        return toBytes("HTTP/1.1 500 Internal Server Error\r\ncontent-length: 0\r\nconnection: close\r\n\r\n");
    }
    boolean has_body = response.status != 204 && response.status != 304;
    if (has_body) { head += "content-length: " + toString(response.body.length) + "\r\n"; }
    head += "connection: close\r\n\r\n";
    mut List<byte> all = toBytes(ref head);
    if (with_body && has_body) { for (byte b : response.body) { add(mut ref all, b); } }
    return all;
}

// Starts to send a response. Most fit into what the system keeps, and are done at once.
void begin(mut ref Connection c, ref Response response) {
    c.out = written(ref response, c.request.method != "HEAD");
    c.request.body = [];
    enter(mut ref c, Stage.Answering);
    sendMore(mut ref c);
}

void sendMore(mut ref Connection c) {
    int n = netWrite(c.socket, ref c.out, c.sent);
    if (n < 0) {
        enter(mut ref c, Stage.Done);
        return;
    }
    c.sent += n;
    if (c.sent < c.out.length) { return; }
    c.out = [];
    if (c.wrong) {
        netFinish(c.socket);
        enter(mut ref c, Stage.Leaving);
    } else {
        enter(mut ref c, Stage.Done);
    }
}

String reason(int status) {
    switch (status) {
        case 200 -> { return "OK"; }
        case 201 -> { return "Created"; }
        case 204 -> { return "No Content"; }
        case 301 -> { return "Moved Permanently"; }
        case 302 -> { return "Found"; }
        case 303 -> { return "See Other"; }
        case 304 -> { return "Not Modified"; }
        case 400 -> { return "Bad Request"; }
        case 401 -> { return "Unauthorized"; }
        case 403 -> { return "Forbidden"; }
        case 404 -> { return "Not Found"; }
        case 405 -> { return "Method Not Allowed"; }
        case 409 -> { return "Conflict"; }
        case 413 -> { return "Content Too Large"; }
        case 429 -> { return "Too Many Requests"; }
        case 431 -> { return "Request Header Fields Too Large"; }
        case 500 -> { return "Internal Server Error"; }
        case 501 -> { return "Not Implemented"; }
        case 503 -> { return "Service Unavailable"; }
        case 505 -> { return "HTTP Version Not Supported"; }
        default -> { return "Status"; }
    }
}

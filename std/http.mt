// A small web server. It answers one request after the other, and closes each connection after its answer.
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
// requests. `serve` returns only if the port cannot be used.
public Result<void> serve<S>(int port, mut ref S state, Response answer(mut ref S state, ref Request request)) {
    int listener = netListen(port)?;
    while (true) {
        int connection = netAccept(listener)?;
        switch (readRequest(connection)) {
            case Got(request) -> {
                Response response = answer(mut ref state, ref request);
                send(connection, ref response, request.method != "HEAD");
            }
            case Wrong(status) -> { send(connection, text(status, reason(status) + "\n"), true); }
            case Gone -> { }
        }
        netClose(connection);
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

// ---- Reading a request ----

enum Incoming { Got(Request request), Wrong(int status), Gone }

int mostHead() { return 16384; }
int mostBody() { return 1048576; }

Incoming readRequest(int connection) {
    mut List<byte> all = [];
    mut int end = -1;                       // where the empty line starts that ends the headers
    while (end < 0) {
        int before = all.length;
        switch (netRead(connection, 8192)) {
            case Ok(more) -> {
                if (more.length == 0) { return Incoming.Gone; }
                for (byte b : more) { add(mut ref all, b); }
            }
            case Fail(message) -> { return Incoming.Gone; }
        }
        for (int i = before; i < all.length && end < 0; i++) {
            if (i >= 3 && all[i] == 10 && all[i - 1] == 13 && all[i - 2] == 10 && all[i - 3] == 13) { end = i - 3; }
        }
        if (end > mostHead() || (end < 0 && all.length > mostHead())) { return Incoming.Wrong(431); }
    }
    mut List<byte> head = [];
    for (int i = 0; i < end; i++) { add(mut ref head, all[i]); }
    switch (fromBytes(ref head)) {
        case Ok(lines) -> { return readHead(connection, split(ref lines, "\r\n"), ref all, end + 4); }
        case Fail(message) -> { return Incoming.Wrong(400); }
    }
}

// `all` has what was read so far, in which the body starts at `start`.
Incoming readHead(int connection, ref List<String> lines, ref List<byte> all, int start) {
    List<String> words = split(ref lines[0], " ");
    if (words.length != 3 || words[0] == "" || slice(words[1] + " ", 0, 1) != "/") { return Incoming.Wrong(400); }
    if (words[2] != "HTTP/1.1" && words[2] != "HTTP/1.0") { return Incoming.Wrong(505); }
    mut Map<String, String> headers = Map {};
    for (int i = 1; i < lines.length; i++) {
        switch (find(ref lines[i], ":")) {
            case Some(at) -> {
                String name = strings.lower(slice(ref lines[i], 0, at));
                String value = trim(slice(ref lines[i], at + 1, countChars(ref lines[i])));
                // Programs could disagree on what these mean, and a hostile request would use that.
                if (!isName(ref name) || !isLine(ref value)) { return Incoming.Wrong(400); }
                if (has(ref headers, ref name) && (name == "content-length" || name == "host")) { return Incoming.Wrong(400); }
                switch (mut ref headers[name]) {
                    case Some(earlier) -> { earlier += ", " + value; }
                    case None -> { put(mut ref headers, copy(ref name), copy(ref value)); }
                }
            }
            case None -> { return Incoming.Wrong(400); }
        }
    }
    if (has(ref headers, "transfer-encoding")) { return Incoming.Wrong(501); }
    String length = orElse(get(ref headers, "content-length"), "0");
    for (byte b : toBytes(ref length)) { if (b < 48 || b > 57) { return Incoming.Wrong(400); } }
    if (length == "") { return Incoming.Wrong(400); }
    if (countBytes(ref length) > 9) { return Incoming.Wrong(413); }
    int size = orElse(number(ref length), 0);
    if (size > mostBody()) { return Incoming.Wrong(413); }
    mut List<byte> body = [];
    for (int i = start; i < all.length && body.length < size; i++) { add(mut ref body, all[i]); }
    if (body.length < size && strings.lower(orElse(get(ref headers, "expect"), "")) == "100-continue") {
        if (!netWrite(connection, toBytes("HTTP/1.1 100 Continue\r\n\r\n"))) { return Incoming.Gone; }
    }
    while (body.length < size) {
        switch (netRead(connection, 65536)) {
            case Ok(more) -> {
                if (more.length == 0) { return Incoming.Gone; }
                for (byte b : more) { if (body.length < size) { add(mut ref body, b); } }
            }
            case Fail(message) -> { return Incoming.Gone; }
        }
    }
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
            return Incoming.Got(Request {
                method: copy(ref words[0]), path: plain, query: query, headers: headers, body: body
            });
        }
        case None -> { return Incoming.Wrong(400); }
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

void send(int connection, ref Response response, boolean with_body) {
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
        netWrite(connection, toBytes("HTTP/1.1 500 Internal Server Error\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"));
        return;
    }
    if (response.status != 204 && response.status != 304) { head += "content-length: " + toString(response.body.length) + "\r\n"; }
    head += "connection: close\r\n\r\n";
    mut List<byte> all = toBytes(ref head);
    if (with_body && response.status != 204 && response.status != 304) {
        for (byte b : response.body) { add(mut ref all, b); }
    }
    netWrite(connection, ref all);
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

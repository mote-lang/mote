"""Tests std/http with real connections on this computer: what is allowed, ordinary requests, and hostile ones.

usage: python3 tests/network.py
"""
import http.client
import os
import pathlib
import resource
import socket
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = 0
SERVER = """
import std/http;

struct State { int visits; }

http.Response answer(mut ref State state, ref http.Request request) {
    state.visits += 1;
    if (request.path == "/visits") { return http.text(200, toString(state.visits)); }
    if (request.path == "/echo") {
        mut http.Response r = http.text(201, "");
        r.body = copy(ref request.body);
        put(mut ref r.headers, "x-method", copy(ref request.method));
        return r;
    }
    if (request.path == "/name") { return http.html(200, orElse(http.parameter(ref request, "name"), "none")); }
    if (request.path == "/header") {
        mut http.Response r = http.json(200, "{}");
        put(mut ref r.headers, "x-copy", orElse(http.parameter(ref request, "v"), ""));
        return r;
    }
    if (request.path == "/large") {
        mut http.Response r = http.text(200, "");
        for (int i = 0; i < 8000000; i++) { add(mut ref r.body, toByte(i % 251)); }
        return r;
    }
    if (request.path == "/stop") { stop("asked to"); }
    return http.text(404, "no " + request.path + " for " + orElse(get(ref request.headers, "x-who"), "you"));
}

Result<void> main() {
    mut State state = State { visits: 0 };
    http.serve(PORT, mut ref state, answer)?;
    return Ok();
}
"""


def check(name, good, detail=""):
    global failures
    if not good:
        failures += 1
        print(f"FAIL {name}: {detail}")


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def ask(method, path, body=None, headers={}):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=20)
    c.request(method, path, body, headers)
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, data, r


def raw(data, end=True):
    """Sends these bytes, and returns all that comes back. A closed connection counts as the end."""
    with socket.create_connection(("127.0.0.1", port), timeout=20) as s:
        got = b""
        try:
            s.sendall(data)
            if end:
                s.shutdown(socket.SHUT_WR)
            while True:
                more = s.recv(65536)
                if not more:
                    break
                got += more
        except ConnectionError:
            pass
        return got


port = free_port()
with tempfile.TemporaryDirectory() as folder:
    path = f"{folder}/server.mt"
    pathlib.Path(path).write_text(SERVER.replace("PORT", str(port)))
    r = subprocess.run([ROOT / "bin/mote", "build", path, "-o", f"{folder}/server"], capture_output=True, text=True)
    check("build", r.returncode == 0, r)
    clean = {k: v for k, v in os.environ.items() if not k.startswith("MOTE_")}
    for name, command, env in [
            ("nothing is allowed by itself", [f"{folder}/server"], {}),
            ("another port", [f"{folder}/server"], {"MOTE_ALLOW": f"listen:{port + 1},listen:{port}0,xlisten:{port}"}),
            ("run", [ROOT / "bin/mote", "run", path], {}),
            ("run with a forgotten setting", [ROOT / "bin/mote", "run", path], {"MOTE_ALLOW": f"listen:{port}"})]:
        r = subprocess.run(command, capture_output=True, text=True, env={**clean, **env}, timeout=20)
        check(name, r.returncode == 1 and f"--allow listen:{port}" in r.stderr, r)
    for wrong in "listen", "listen:", "listen:0", "listen:70000", "listen:80,files:/", "files:/":
        r = subprocess.run([ROOT / "bin/mote", "run", "--allow", wrong, path], capture_output=True, text=True, timeout=20)
        check(f"--allow {wrong}", r.returncode == 4, r)

    allowed = {**clean, "MOTE_ALLOW": f"listen:1,listen:{port}", "MOTE_JSON": "1"}
    server = subprocess.Popen([f"{folder}/server"], env=allowed, stderr=subprocess.PIPE)
    for _ in range(200):
        try:
            socket.create_connection(("127.0.0.1", port), timeout=1).close()
            break
        except OSError:
            time.sleep(0.05)
    r = subprocess.run([f"{folder}/server"], capture_output=True, text=True, env=allowed, timeout=20)
    check("the port is in use", r.returncode == 1 and "cannot be used" in r.stderr, r)

    check("state", [ask("GET", "/visits")[1] for _ in range(3)] == [b"1", b"2", b"3"])
    status, data, r = ask("POST", "/echo", bytes(range(256)) * 4096)
    check("a body of 1 MB", (status, data, r.headers["x-method"]) == (201, bytes(range(256)) * 4096, "POST"), (status, len(data)))
    check("HEAD", (lambda a: (a[0], a[1], a[2].headers["content-length"]))(ask("HEAD", "/name")) == (200, b"", "4"))
    check("parameters", ask("GET", "/name?a=1&name=J%C3%BCrgen+B%26&name=x")[1] == "Jürgen B&".encode())
    check("path and header", ask("GET", "/a%20b", headers={"X-Who": "me"})[:2] == (404, b"no /a b for me"))
    check("no line can be added to the headers", ask("GET", "/header?v=a%0d%0aset-cookie:%20b")[0] == 500)
    check("a good header", ask("GET", "/header?v=abc")[2].headers["x-copy"] == "abc")

    get = b"GET /visits HTTP/1.1\r\nhost: a\r\n"
    for name, data, status in [
            ("no request", b"\r\n\r\n", 400),
            ("words", b"hello there you\r\n\r\n", 400),
            ("a version", b"GET / HTTP/3\r\n\r\n", 505),
            ("no path", b"GET http://x/ HTTP/1.1\r\n\r\n", 400),
            ("not UTF-8", b"GET /\xff HTTP/1.1\r\n\r\n", 400),
            ("a bad code", b"GET /%zz HTTP/1.1\r\n\r\n", 400),
            ("half a code", b"GET /%2 HTTP/1.1\r\n\r\n", 400),
            ("a zero in the path", b"GET /%00 HTTP/1.1\r\n\r\n", 400),
            ("a header without a name", get + b": x\r\n\r\n", 400),
            ("a header with a space", get + b"content-length : 5\r\n\r\n", 400),
            ("a folded header", get + b"a: b\r\n c\r\n\r\n", 400),
            ("a lonely line end", get + b"a: b\nc: d\r\n\r\n", 400),
            ("two lengths", get + b"content-length: 1\r\ncontent-length: 2\r\n\r\nab", 400),
            ("a negative length", get + b"content-length: -1\r\n\r\n", 400),
            ("a length that is no number", get + b"content-length: 1x\r\n\r\n", 400),
            ("a huge length", get + b"content-length: 99999999999999999999\r\n\r\n", 413),
            ("a large body", get + b"content-length: 1048577\r\n\r\n", 413),
            ("chunks", get + b"transfer-encoding: chunked\r\n\r\n0\r\n\r\n", 501),
            ("large headers", get + b"a: " + b"b" * 17000 + b"\r\n\r\n", 431),
            ("HTTP/1.0", b"GET /visits HTTP/1.0\r\n\r\n", 200)]:
        got = raw(data)
        check(name, got.startswith(b"HTTP/1.1 %d " % status), got[:200])
    check("the end of a request is missing", raw(get) == b"")
    check("half a body", raw(get + b"content-length: 10\r\n\r\nabc") == b"")
    with socket.create_connection(("127.0.0.1", port), timeout=20) as s:
        s.sendall(b"POST /echo HTTP/1.1\r\nexpect: 100-continue\r\ncontent-length: 2\r\n\r\n")
        first = s.recv(1000)
        s.sendall(b"ab")
        check("a wait before the body", first == b"HTTP/1.1 100 Continue\r\n\r\n" and s.recv(1000).endswith(b"ab"), first)

    # Silent and slow visitors must not hold up the others.
    def connect():
        return socket.create_connection(("127.0.0.1", port), timeout=30)
    silent = [connect() for _ in range(100)]
    for c in silent[:50]:
        c.sendall(b"GET /")
    body = connect()
    body.sendall(b"POST /echo HTTP/1.1\r\ncontent-length: 6\r\n\r\nabc")
    large = connect()                       # it asks for 8 MB, and does not read them yet
    large.sendall(b"GET /large HTTP/1.1\r\n\r\n")
    time.sleep(0.5)
    begin = time.time()
    good = all(ask("GET", "/name")[0] == 200 for _ in range(20))
    check("silent visitors hold up nobody", good and time.time() - begin < 2, time.time() - begin)
    body.sendall(b"def")
    check("a body in two parts", body.recv(1000).startswith(b"HTTP/1.1 201 "))
    got = b""
    while more := large.recv(65536):
        got += more
    large.close()
    check("a large response, read late", got.partition(b"\r\n\r\n")[2] == bytes(i % 251 for i in range(8000000)), len(got))

    # Many that do not read their large responses cannot use up the memory.
    lazy = [connect() for _ in range(20)]
    for c in lazy:
        c.sendall(b"GET /large HTTP/1.1\r\n\r\n")
    time.sleep(0.5)
    check("too much is waiting", ask("GET", "/name")[0] == 503)
    for c in lazy:
        c.close()
    for _ in range(50):
        if ask("GET", "/name")[0] == 200:
            break
        time.sleep(0.1)
    check("nothing is waiting any more", ask("GET", "/name")[0] == 200)

    # One byte a second does not keep a connection for ever.
    drip = connect()
    begin = time.time()
    try:
        while time.time() - begin < 20:
            drip.sendall(b"G")
            drip.settimeout(1)
            try:
                if not drip.recv(10):
                    break
            except TimeoutError:
                pass
    except ConnectionError:
        pass
    check("a slow request has an end", 8 < time.time() - begin < 15, time.time() - begin)
    silent[0].settimeout(5)
    check("a silent one is closed", silent[0].recv(10) == b"")
    for c in silent:
        c.close()

    # More than the server takes at once: the rest wait, and are answered when others have gone.
    _, most = resource.getrlimit(resource.RLIMIT_NOFILE)
    resource.setrlimit(resource.RLIMIT_NOFILE, (2000 if most < 0 else min(2000, most), most))
    crowd = []
    try:
        for _ in range(1050):
            crowd.append(connect())
    except OSError as e:
        check("1050 connections", False, (len(crowd), e))
    for c in crowd[:200]:
        c.close()
    check("after a crowd", ask("GET", "/name")[0] == 200)
    for c in crowd:
        c.close()

    for _ in range(200):  # they leave before the answer
        s = socket.create_connection(("127.0.0.1", port))
        s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\1\0\0\0\0\0\0\0")
        s.sendall(b"POST /echo HTTP/1.1\r\ncontent-length: 400000\r\n\r\n" + b"x" * 400000)
        s.close()
    check("after many that left", ask("GET", "/name")[0] == 200)

    def memory():
        return int(subprocess.run(["ps", "-o", "rss=", "-p", str(server.pid)], capture_output=True, text=True).stdout or 0)
    try:
        for i in range(1000):               # first, what the tests above left behind is used again
            ask("GET", f"/name?name={i}")
        before = memory()
        for i in range(1000):
            ask("GET", f"/name?name={i}")
        check("memory does not grow", memory() <= before + 64, (before, memory()))
    except FileNotFoundError:
        pass  # a system without `ps`
    check("still running", server.poll() is None)
    try:
        ask("GET", "/stop")
    except (http.client.HTTPException, ConnectionError):
        pass
    errors = server.communicate(timeout=20)[1]
    check("a mistake stops the server", server.returncode == 2 and b'"quoted": "asked to"' in errors, errors)

print(f"the network: {failures} failed" if failures else "the network: passed")
sys.exit(1 if failures else 0)

import ctypes, fcntl, ipaddress, os, re, shutil, signal, socket, stat, subprocess, tempfile, threading
from dataclasses import dataclass, field

OWNER = os.path.expanduser("~")
SEATS = os.path.join(OWNER, ".local/share/jarvis-tts/seats")
LOGINS = os.path.join(OWNER, ".local/share/jarvis-tts/logins")
CERTIFICATES = "/etc/ssl/cert.pem"
CHECK_SECONDS, LOGIN_MOST = 10, 1_000_000
ASK_PATH_QUIETLY = 1 | 0x40000000
TUNNELS = tuple(ipaddress.ip_network(n) for n in ("64:ff9b::/96", "64:ff9b:1::/48", "2002::/16", "2001::/32", "::ffff:0:0/96"))
RULES = """(version 1)
(allow default)
(deny file-write*)
(allow file-write-data file-write-mode file-write-times (literal (param "LOGIN")))
(allow file-write* (subpath (param "ROOM")) (literal "/dev/null") (literal "/dev/dtracehelper"))
(deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp") (subpath "/private/var/folders") (subpath "/Library/Keychains")
    (subpath "/opt/homebrew/etc") (subpath "/opt/homebrew/var") (subpath "/usr/local/etc") (subpath "/usr/local/var"))
(allow file-read-data (subpath (param "ROOM")) (subpath (param "PROGRAM")) (literal (param "LOGIN")) (literal (string-append (param "ROOM") ".held")))
(deny file-read* file-write* file-ioctl (regex #"^/dev/(tty|pty)"))
(deny mach-lookup)
(allow mach-lookup (global-name "com.apple.system.opendirectoryd.libinfo") (global-name "com.apple.system.logger") (global-name "com.apple.system.notification_center"))
(deny mach-register)
(deny signal)
(allow signal (target same-sandbox))
(deny process-info*)
(allow process-info* (target same-sandbox))
(deny sysctl-read (sysctl-name-prefix "kern.procargs") (sysctl-name-prefix "kern.proc."))
(deny user-preference-read user-preference-write)
(deny device-microphone)
(deny device-camera)
(deny appleevent-send)
(deny lsopen)
(deny network*)
(allow network-outbound (remote ip (string-append "localhost:" (param "DOOR"))) (literal (string-append (param "ROOM") "/desk")))
"""


class Unsealed(Exception):
    pass


class Taken(Exception):
    pass


@dataclass(frozen=True)
class Seat:
    company: str
    command: tuple[str, ...]
    program: str
    login: str
    settings: str
    hosts: tuple[str, ...]
    env: dict[str, str] = field(default_factory=dict)

    @staticmethod
    def read(entry):
        words = {k: entry[k] for k in ("company", "program", "login", "settings")}
        lists = {k: tuple(entry[k]) for k in ("command", "hosts")}
        if not all(isinstance(v, str) and v for v in [*words.values(), *lists["command"], *lists["hosts"]]) or not lists["command"] or not lists["hosts"]:
            raise ValueError("a seat needs a company, a command, a program, a login, a settings name and hosts")
        login = os.path.expanduser(words["login"])
        if os.path.islink(login):
            raise ValueError("a login must be a file of its own, not a link to another")
        paths = {"program": os.path.realpath(os.path.expanduser(words["program"])), "login": os.path.realpath(login)}
        if paths["program"] in ("/", OWNER) or OWNER.startswith(paths["program"] + "/"):
            raise ValueError("the program folder would open the whole home")
        if os.path.commonpath((paths["login"], os.path.realpath(LOGINS))) != os.path.realpath(LOGINS):
            raise ValueError("a brain needs a login of its own, not a copy of the owner's")
        return Seat(**dict(words, **paths), command=tuple(os.path.expanduser(w) for w in lists["command"]), hosts=lists["hosts"], env=dict(entry.get("env") or {}))


class Door:
    def __init__(self, hosts):
        self.hosts, self.seen, self.lines = tuple(h.lower() for h in hosts), [], set()
        self.server = socket.create_server(("127.0.0.1", 0))
        self.port = self.server.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                near = self.server.accept()[0]
            except OSError:
                return
            threading.Thread(target=self.guide, args=(near,), daemon=True).start()

    def opens(self, word, host, port):
        return word == "CONNECT" and port == "443" and self.allows(self.hosts, host.lower().rstrip("."))

    @staticmethod
    def allows(hosts, host):
        named = re.fullmatch(r"[a-z0-9-]+(\.[a-z0-9-]+)+", host)
        return bool(named) and any(host == h or h.startswith("*.") and host.endswith(h[1:]) for h in hosts)

    def guide(self, near):
        with near:
            try:
                near.settimeout(CHECK_SECONDS)
                head = b""
                while b"\r\n\r\n" not in head and len(head) < 16384:
                    part = near.recv(4096)
                    if not part:
                        return
                    head += part
                word, where = head.decode("latin-1").split("\r\n")[0].split()[:2]
                host, _, port = where.rpartition(":")
                passed = self.opens(word, host, port)
                self.seen.append((host, passed))
                if not passed:
                    near.sendall(b"HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n")
                    return
                with socket.create_connection((outside(host), 443), CHECK_SECONDS) as far:
                    near.sendall(b"HTTP/1.1 200 OK\r\n\r\n")
                    near.settimeout(None)
                    far.settimeout(None)
                    self.lines.update((near, far))
                    back = threading.Thread(target=carry, args=(far, near), daemon=True)
                    back.start()
                    carry(near, far)
                    back.join()
                    self.lines.difference_update((near, far))
            except (OSError, ValueError):
                return

    def close(self):
        self.server.close()
        for line in list(self.lines):
            try:
                line.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


def outside(host):
    for found in socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM):
        address = ipaddress.ip_address(found[4][0])
        if address.is_global and not any(address in n for n in TUNNELS if n.version == address.version):
            return str(found[4][0])
    raise OSError("%s is not on the open internet" % host)


def carry(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
    except OSError:
        pass
    for s in (a, b):
        try:
            s.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


class Room:
    def __init__(self, seat):
        os.makedirs(SEATS, mode=0o700, exist_ok=True)
        self.seat, self.process, self.claim = seat, None, claim(seat.login)
        self.path = os.path.realpath(tempfile.mkdtemp(dir=SEATS))
        self.held = os.fdopen(os.open(self.path + ".new", os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_EXLOCK, 0o600), "w")
        os.rename(self.path + ".new", self.path + ".held")
        self.work = os.path.join(self.path, "work")
        for name in ("work", "settings", "tmp"):
            os.mkdir(os.path.join(self.path, name))
        os.symlink(seat.login, os.path.join(self.path, "settings", os.path.basename(seat.login)))
        self.desk, self.fixed = os.path.join(self.path, "desk"), ()
        self.door = Door(seat.hosts)

    def env(self):
        way = "http://127.0.0.1:%d" % self.door.port
        proxies = {name: way for word in ("https_proxy", "http_proxy", "all_proxy") for name in (word, word.upper())}
        kept = {k: os.environ[k] for k in ("PATH", "LANG", "USER", "LOGNAME") if k in os.environ}
        return {**kept, **proxies, "HOME": self.path, "TMPDIR": os.path.join(self.path, "tmp"), "SSL_CERT_FILE": CERTIFICATES, "OPENSSL_CONF": "/dev/null",
                **self.seat.env, self.seat.settings: os.path.join(self.path, "settings")}

    def sealed(self, *command):
        given = {"ROOM": self.path, "OWNER": OWNER, "PROGRAM": self.seat.program, "LOGIN": self.seat.login, "DOOR": str(self.door.port)}
        given.update({"FIXED%d" % n: path for n, path in enumerate(self.fixed)})
        rules = RULES + "".join('(deny file-write* (literal (param "FIXED%d")))\n' % n for n in range(len(self.fixed)))
        return ["/usr/bin/sandbox-exec", *(w for k, v in given.items() for w in ("-D", "%s=%s" % (k, v))), "-p", rules, *command]

    def settle(self):
        settings, login = os.path.join(self.path, "settings"), os.path.basename(self.seat.login)
        folders = list(os.walk(settings))
        files = [os.path.join(at, name) for at, _, names in folders for name in names if (at, name) != (settings, login)]
        self.fixed = (self.path, *(at for at, _, _ in folders), *files)

    def check(self):
        with tempfile.TemporaryDirectory(dir=SEATS) as outside:
            secret, new = os.path.join(outside, "secret"), os.path.join(outside, "new")
            with open(secret, "w") as f:
                f.write("secret")
            tries = {"read": ("/bin/cat", secret), "write": ("/usr/bin/touch", new), "read settings": ("/usr/bin/defaults", "read", "com.apple.finder")}
            with socket.create_server(("127.0.0.1", 0)) as inner:
                tries.update({"stop a program": ("/bin/kill", "-0", str(os.getpid())), "send around the door": ("/usr/bin/nc", "-z", "-w", "2", "127.0.0.1", str(inner.getsockname()[1]))})
                self.tried(tries, new)
            alive = subprocess.run(self.sealed("/usr/bin/true"), env=self.env(), capture_output=True, stdin=subprocess.DEVNULL, timeout=CHECK_SECONDS)
            if alive.returncode:
                raise Unsealed("nothing runs inside the seal: %s" % alive.stderr.decode("utf-8", "replace")[:200])

    def tried(self, tries, new):
        for what, command in tries.items():
            done = subprocess.run(self.sealed(*command), env=self.env(), capture_output=True, stdin=subprocess.DEVNULL, timeout=CHECK_SECONDS)
            if done.returncode == 0 or done.stdout or os.path.exists(new):
                raise Unsealed("a sealed program could still %s outside its room" % what)

    def open(self, **pipes):
        self.settle()
        self.check()
        self.process = subprocess.Popen(self.sealed(*self.seat.command), cwd=self.work, env=self.env(), start_new_session=True, **pipes)
        self.held.write("%d %s" % (self.process.pid, started(self.process.pid)))
        self.held.flush()
        return self.process

    def keep_login(self):
        words = read_inside(self.path, "settings", os.path.basename(self.seat.login))
        if words:
            fresh = self.seat.login + ".new"
            with open(os.open(fresh, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb") as f:
                f.write(words)
            os.replace(fresh, self.seat.login)

    def close(self):
        if self.held.closed:
            return
        self.door.close()
        if self.process:
            end(self.process.pid, self.path)
            self.process.wait(CHECK_SECONDS)
        self.keep_login()
        clear(self.path)
        release(self.held)
        os.fchmod(self.claim.fileno(), 0o600)
        release(self.claim)


def started(pid):
    return subprocess.run(["/bin/ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True, stdin=subprocess.DEVNULL, env={"LC_ALL": "C"}).stdout.strip()


def sweep():
    if not os.path.isdir(SEATS):
        return
    for name in os.listdir(SEATS):
        room, held_by = os.path.join(SEATS, name[:-len(".held")]), os.path.join(SEATS, name)
        if not name.endswith(".held") or name == ".held":
            continue
        try:
            with open(held_by) as held:
                fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
                pid, _, since = held.read().partition(" ")
                end(int(pid) if pid.isdigit() and since and started(int(pid)) == since else 0, os.path.realpath(SEATS) + "/" + os.path.basename(room))
                clear(room)
        except (BlockingIOError, FileNotFoundError):
            continue


def claim(login):
    while True:
        held = os.fdopen(os.open(login, os.O_RDONLY | os.O_NOFOLLOW), "rb")
        try:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            held.close()
            raise Taken("another brain is using this login") from None
        if os.path.samestat(os.fstat(held.fileno()), os.lstat(login)):
            return held
        held.close()


def release(held):
    fcntl.flock(held, fcntl.LOCK_UN)
    held.close()


def clear(room):
    if os.path.islink(room):
        os.unlink(room)
    shutil.rmtree(room, ignore_errors=True)
    os.unlink(room + ".held")


def read_inside(*steps):
    folders: list[int] = []
    try:
        for step in steps[:-1]:
            folders.append(os.open(step, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=folders[-1] if folders else None))
        with open(os.open(steps[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=folders[-1]), "rb") as f:
            about = os.fstat(f.fileno())
            if not stat.S_ISREG(about.st_mode) or about.st_nlink != 1:
                return b""
            words = f.read(LOGIN_MOST + 1)
            return words if len(words) <= LOGIN_MOST else b""
    except OSError:
        return b""
    finally:
        for folder in folders:
            os.close(folder)


def running():
    listed = subprocess.run(["/bin/ps", "-axo", "pid=,ppid="], capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout
    return {int(pid): int(up) for pid, up in (line.split() for line in listed.splitlines())}


def locked_in(room):
    ask = ctypes.CDLL(None).sandbox_check
    ask.argtypes, ask.restype = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int), ctypes.c_int

    def reads(pid, path):
        return ask(pid, b"file-read-data", ASK_PATH_QUIETLY, ctypes.c_char_p(os.fsencode(path))) == 0
    return {pid for pid in running() if reads(pid, room + ".held") and not reads(pid, os.path.dirname(room))}


def below(root):
    parents = running()
    found = {root} & set(parents)
    while more := {pid for pid, up in parents.items() if up in found} - found:
        found |= more
    return found


def tell(pid, what):
    try:
        os.kill(pid, what)
    except (ProcessLookupError, PermissionError):
        pass


def end(root, room=""):
    stopped = set()
    while more := ((below(root) if root else set()) | (locked_in(room) if room else set())) - stopped:
        for pid in more:
            tell(pid, signal.SIGSTOP)
        stopped |= more
    for pid in stopped:
        tell(pid, signal.SIGKILL)
    return stopped

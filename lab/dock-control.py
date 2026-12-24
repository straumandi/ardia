import json, socket


class Control:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.settimeout(20)
        self.s.connect(str(path))
        self.rest, self.n = b"", 0
        self("hello", protocol=4)

    def __call__(self, method, **params):
        self.n += 1
        self.s.sendall((json.dumps({"id": self.n, "method": method, "params": params}) + "\n").encode())
        while True:
            while b"\n" in self.rest:
                line, self.rest = self.rest.split(b"\n", 1)
                reply = json.loads(line)
                if reply.get("id") == self.n:
                    if reply.get("error"):
                        raise RuntimeError(f"{method}: {reply['error']}")
                    return reply.get("result")
            chunk = self.s.recv(1 << 16)
            if not chunk:
                raise RuntimeError(f"{method}: closed")
            self.rest += chunk

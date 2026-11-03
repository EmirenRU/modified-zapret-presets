# The script is created by Emiren
# Tidies the lists in this folder without changing what they match.
# Run from /lists:  python duplicates-remover.py   (--check: only report, --test: self-check)
import ipaddress
import re
import sys
from pathlib import Path

# Wildcards ("*.x.com"), leading dots and other odd lines never match this, so they are kept as they are.
PLAIN = re.compile(r"[a-z0-9_-]+(\.[a-z0-9_-]+)+")


def tidy_hosts(lines):
    # shortcut: relies on zapret matching a listed domain and all its subdomains (per its docs), not tested on winws
    seen = dict.fromkeys(l.strip().lower() for l in lines if l.strip())
    plain = {l for l in seen if PLAIN.fullmatch(l)}

    def covered(d):
        p = d.split(".")
        return any(".".join(p[i:]) in plain for i in range(1, len(p) - 1))

    return [l for l in seen if not (l in plain and covered(l))]


def tidy_ipset(lines):
    nets, other = [], {}
    for l in (x.strip() for x in lines):
        if not l:
            continue
        try:
            nets.append(ipaddress.ip_network(l, strict=False))
        except ValueError:
            other[l] = None  # never drop what we cannot read
    out = []
    for v in (4, 6):
        out += ipaddress.collapse_addresses(n for n in nets if n.version == v)
    return [str(n.network_address) if n.prefixlen == n.max_prefixlen else str(n) for n in out] + list(other)


def selftest():
    assert tidy_ipset(["10.0.0.0/25", "10.0.0.128/25", "10.0.0.5", "junk"]) == ["10.0.0.0/24", "junk"]
    assert tidy_hosts(["a.com", "B.a.com", "b.a.com", "x.y", "*.a.com", ".a.com"]) == ["a.com", "x.y", "*.a.com", ".a.com"]
    print("ok")


def main(check):
    for p in sorted(Path(".").glob("*.txt")):
        if p.name.endswith("-user.txt") or p.name == "ipset-all.txt":  # service.bat and the IPSet menu own these
            continue
        tidy = tidy_ipset if p.name.startswith("ipset") else tidy_hosts if p.name.startswith("list") else None
        if tidy is None:
            continue
        raw = p.read_bytes()
        lines = raw.decode("utf-8").splitlines()
        new = tidy(lines)
        print(f"{p.name}: {len(lines)} -> {len(new)}")
        if not check and new != lines:
            p.write_bytes(("\r\n" if b"\r\n" in raw else "\n").join(new).encode())


if __name__ == "__main__":
    selftest() if "--test" in sys.argv else main("--check" in sys.argv)

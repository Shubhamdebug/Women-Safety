"""
Zero-config local network discovery for the KAVACH backend.

Makes the mobile app work across any shared Wi-Fi router, AP, or mobile hotspot
without hardcoding or recompiling an IP address:

1. mDNS / DNS-SD responder (UDP 224.0.0.251:5353):
   - Resolves `<mdns_hostname>` (default `kavach.local`) to the laptop's IP on
     the matching network interface.
   - Advertises `_kavach._tcp.local.` for Android NsdManager / DNS-SD clients.
2. UDP discovery responder (UDP port 5001):
   - Answers `KAVACH_DISCOVER` broadcasts (essential for Android mobile hotspots
     where OS mDNS may not bridge the hotspot interface).
"""

from __future__ import annotations

import ipaddress
import json
import os
import socket
import struct
import threading
import time
from typing import Iterable

MDNS_ADDR = "224.0.0.251"
MDNS_PORT = 5353
DEFAULT_DISCOVERY_PORT = 5001
DEFAULT_MDNS_HOSTNAME = "kavach.local"
SERVICE_TYPE = "_kavach._tcp.local."
DNS_SD_META = "_services._dns-sd._udp.local."

QTYPE_A = 1
QTYPE_PTR = 12
QTYPE_TXT = 16
QTYPE_SRV = 33
QTYPE_ANY = 255
QCLASS_IN = 1


def _normalize_fqdn(name: str) -> str:
    cleaned = name.strip().rstrip(".").lower()
    return f"{cleaned}." if cleaned else ""


def encode_dns_name(name: str) -> bytes:
    """Encode a domain name into wire-format length-prefixed labels."""
    parts = [p for p in name.strip(".").split(".") if p]
    out = bytearray()
    for part in parts:
        raw = part.encode("utf-8")
        if len(raw) > 63:
            raise ValueError(f"DNS label too long: {part}")
        out.append(len(raw))
        out.extend(raw)
    out.append(0)
    return bytes(out)


def decode_dns_name(packet: bytes, offset: int) -> tuple[str, int]:
    """Decode a DNS name from [packet] at [offset], handling compression pointers."""
    labels: list[str] = []
    visited: set[int] = set()
    cur = offset
    jumped = False
    next_offset = offset

    while cur < len(packet):
        if cur in visited:
            raise ValueError("DNS compression pointer loop")
        visited.add(cur)
        length = packet[cur]
        if length == 0:
            if not jumped:
                next_offset = cur + 1
            break
        if (length & 0xC0) == 0xC0:
            if cur + 1 >= len(packet):
                raise ValueError("Truncated DNS compression pointer")
            ptr = ((length & 0x3F) << 8) | packet[cur + 1]
            if not jumped:
                next_offset = cur + 2
                jumped = True
            cur = ptr
            continue
        cur += 1
        if cur + length > len(packet):
            raise ValueError("Truncated DNS label")
        labels.append(packet[cur : cur + length].decode("utf-8", errors="replace"))
        cur += length
        if not jumped:
            next_offset = cur

    name = ".".join(labels)
    return (f"{name}." if name else "."), next_offset


def parse_dns_questions(packet: bytes) -> tuple[int, int, list[tuple[str, int, int]]]:
    """Return (tx_id, flags, [(qname_fqdn, qtype, qclass), ...]) from a DNS packet."""
    if len(packet) < 12:
        return 0, 0, []
    tx_id, flags, qdcount, _, _, _ = struct.unpack("!HHHHHH", packet[:12])
    # Only process queries (QR bit == 0).
    if flags & 0x8000:
        return tx_id, flags, []
    offset = 12
    questions: list[tuple[str, int, int]] = []
    for _ in range(qdcount):
        if offset >= len(packet):
            break
        qname, offset = decode_dns_name(packet, offset)
        if offset + 4 > len(packet):
            break
        qtype, qclass = struct.unpack("!HH", packet[offset : offset + 4])
        offset += 4
        questions.append((qname.lower(), qtype, qclass))
    return tx_id, flags, questions


def _rr(name: str, rtype: int, rclass: int, ttl: int, rdata: bytes) -> bytes:
    return (
        encode_dns_name(name)
        + struct.pack("!HHIH", rtype, rclass, ttl, len(rdata))
        + rdata
    )


def _txt_rdata(entries: Iterable[str]) -> bytes:
    buf = bytearray()
    for item in entries:
        raw = item.encode("utf-8")
        buf.append(len(raw))
        buf.extend(raw)
    return bytes(buf)


def build_mdns_response(
    tx_id: int,
    questions: list[tuple[str, int, int]],
    ip: str,
    http_port: int,
    hostname: str = DEFAULT_MDNS_HOSTNAME,
    instance_label: str = "KAVACH Backend",
) -> bytes | None:
    """Build an mDNS response packet for matching questions, or None if unrelated."""
    host_fqdn = _normalize_fqdn(hostname)
    instance_fqdn = f"{instance_label}.{SERVICE_TYPE}".lower()
    instance_display = f"{instance_label}.{SERVICE_TYPE}"
    host_display = hostname.strip().rstrip(".") + "."

    answers: list[bytes] = []
    additionals: list[bytes] = []
    seen_records: set[tuple[str, int]] = set()

    def add_answer(key: tuple[str, int], rr_bytes: bytes) -> None:
        if key not in seen_records:
            seen_records.add(key)
            answers.append(rr_bytes)

    def add_additional(key: tuple[str, int], rr_bytes: bytes) -> None:
        if key not in seen_records:
            seen_records.add(key)
            additionals.append(rr_bytes)

    try:
        ip_rdata = socket.inet_aton(ip)
    except OSError:
        return None

    srv_rdata = struct.pack("!HHH", 0, 0, http_port) + encode_dns_name(host_display)
    txt_rdata = _txt_rdata(["service=kavach", f"port={http_port}", "path=/api"])

    for qname, qtype, qclass in questions:
        base_class = qclass & 0x7FFF
        if base_class not in (QCLASS_IN, 255):
            continue

        if qname == host_fqdn and qtype in (QTYPE_A, QTYPE_ANY):
            add_answer(
                (host_fqdn, QTYPE_A),
                _rr(host_display, QTYPE_A, 0x8001, 120, ip_rdata),
            )
        elif qname == SERVICE_TYPE and qtype in (QTYPE_PTR, QTYPE_ANY):
            add_answer(
                (SERVICE_TYPE, QTYPE_PTR),
                _rr(SERVICE_TYPE, QTYPE_PTR, QCLASS_IN, 120, encode_dns_name(instance_display)),
            )
            add_additional(
                (instance_fqdn, QTYPE_SRV),
                _rr(instance_display, QTYPE_SRV, 0x8001, 120, srv_rdata),
            )
            add_additional(
                (instance_fqdn, QTYPE_TXT),
                _rr(instance_display, QTYPE_TXT, 0x8001, 120, txt_rdata),
            )
            add_additional(
                (host_fqdn, QTYPE_A),
                _rr(host_display, QTYPE_A, 0x8001, 120, ip_rdata),
            )
        elif qname == DNS_SD_META and qtype in (QTYPE_PTR, QTYPE_ANY):
            add_answer(
                (DNS_SD_META, QTYPE_PTR),
                _rr(DNS_SD_META, QTYPE_PTR, QCLASS_IN, 120, encode_dns_name(SERVICE_TYPE)),
            )
        elif qname == instance_fqdn and qtype in (QTYPE_SRV, QTYPE_TXT, QTYPE_ANY):
            if qtype in (QTYPE_SRV, QTYPE_ANY):
                add_answer(
                    (instance_fqdn, QTYPE_SRV),
                    _rr(instance_display, QTYPE_SRV, 0x8001, 120, srv_rdata),
                )
            if qtype in (QTYPE_TXT, QTYPE_ANY):
                add_answer(
                    (instance_fqdn, QTYPE_TXT),
                    _rr(instance_display, QTYPE_TXT, 0x8001, 120, txt_rdata),
                )
            add_additional(
                (host_fqdn, QTYPE_A),
                _rr(host_display, QTYPE_A, 0x8001, 120, ip_rdata),
            )

    if not answers:
        return None

    header = struct.pack(
        "!HHHHHH",
        tx_id,
        0x8400,  # Standard query response, authoritative
        0,
        len(answers),
        0,
        len(additionals),
    )
    return header + b"".join(answers) + b"".join(additionals)


def get_local_ipv4_interfaces() -> list[tuple[str, str]]:
    """Return active non-loopback (ip, netmask) tuples across all adapters."""
    results: list[tuple[str, str]] = []
    seen_ips: set[str] = set()

    try:
        import psutil  # type: ignore

        for addrs in psutil.net_if_addrs().values():
            for addr in addrs:
                if addr.family == socket.AF_INET:
                    ip = addr.address
                    mask = addr.netmask or "255.255.255.0"
                    if _is_usable_lan_ip(ip) and ip not in seen_ips:
                        seen_ips.add(ip)
                        results.append((ip, mask))
    except Exception:
        pass

    if not results:
        try:
            for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
                ip = info[4][0]
                if _is_usable_lan_ip(ip) and ip not in seen_ips:
                    seen_ips.add(ip)
                    results.append((ip, "255.255.255.0"))
        except OSError:
            pass

    return results


def _is_usable_lan_ip(ip: str) -> bool:
    return bool(ip) and not ip.startswith("127.") and not ip.startswith("169.254.")


def pick_best_ip_for_peer(
    peer_ip: str, interfaces: list[tuple[str, str]] | None = None
) -> str | None:
    """Choose the local IPv4 address reachable from [peer_ip]."""
    if peer_ip.startswith("127."):
        return "127.0.0.1"
    if interfaces is None:
        interfaces = get_local_ipv4_interfaces()

    try:
        peer_addr = ipaddress.IPv4Address(peer_ip)
        for ip, mask in interfaces:
            try:
                net = ipaddress.IPv4Network(f"{ip}/{mask}", strict=False)
                if peer_addr in net:
                    return ip
            except ValueError:
                continue
    except ValueError:
        pass

    # Ask the OS routing table which source IP reaches peer_ip.
    if peer_ip and peer_ip != "0.0.0.0":
        try:
            probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            try:
                probe.connect((peer_ip, 9))
                routed_ip = probe.getsockname()[0]
                if _is_usable_lan_ip(routed_ip):
                    return routed_ip
            finally:
                probe.close()
        except OSError:
            pass

    # Prefer common Wi-Fi / hotspot subnets over VirtualBox/Docker virtual ranges.
    for ip, _ in interfaces:
        if ip.startswith("192.168.") and not ip.startswith("192.168.56."):
            return ip
    for ip, _ in interfaces:
        if ip.startswith("10."):
            return ip
    return interfaces[0][0] if interfaces else None


class DiscoveryService:
    """Runs background mDNS and UDP broadcast responders for zero-config discovery."""

    def __init__(
        self,
        http_port: int = 5000,
        discovery_port: int = DEFAULT_DISCOVERY_PORT,
        mdns_hostname: str = DEFAULT_MDNS_HOSTNAME,
    ) -> None:
        self.http_port = http_port
        self.discovery_port = discovery_port
        self.mdns_hostname = mdns_hostname.strip().rstrip(".") or DEFAULT_MDNS_HOSTNAME
        self._stop = threading.Event()
        self._threads: list[threading.Thread] = []
        self._udp_sock: socket.socket | None = None
        self._mdns_sock: socket.socket | None = None
        self._joined_ips: set[str] = set()

    def start(self) -> None:
        if self._threads:
            return
        self._stop.clear()
        for name, target in (
            ("kavach-udp-discovery", self._run_udp_discovery),
            ("kavach-mdns-responder", self._run_mdns_responder),
        ):
            t = threading.Thread(target=target, name=name, daemon=True)
            t.start()
            self._threads.append(t)

    def stop(self) -> None:
        self._stop.set()
        for sock in (self._udp_sock, self._mdns_sock):
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
        for t in self._threads:
            t.join(timeout=1.5)
        self._threads.clear()

    def _run_udp_discovery(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self._udp_sock = sock
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            sock.bind(("0.0.0.0", self.discovery_port))
            sock.settimeout(1.0)
        except OSError as exc:
            print(f"[discovery] UDP responder disabled on port {self.discovery_port}: {exc}")
            sock.close()
            return

        while not self._stop.is_set():
            try:
                data, addr = sock.recvfrom(1024)
            except socket.timeout:
                continue
            except OSError:
                break

            text = data.decode("utf-8", errors="ignore").strip()
            if not text.startswith("KAVACH_DISCOVER"):
                continue

            peer_ip = addr[0]
            ip = pick_best_ip_for_peer(peer_ip)
            if not ip:
                continue

            payload = json.dumps(
                {
                    "service": "kavach",
                    "hostname": self.mdns_hostname,
                    "ip": ip,
                    "port": self.http_port,
                    "url": f"http://{ip}:{self.http_port}",
                }
            ).encode("utf-8")
            try:
                sock.sendto(payload, addr)
            except OSError:
                pass

    def _join_mdns_interfaces(self, sock: socket.socket) -> None:
        interfaces = get_local_ipv4_interfaces()
        active_ips = {ip for ip, _ in interfaces}
        for ip in active_ips - self._joined_ips:
            try:
                mreq = socket.inet_aton(MDNS_ADDR) + socket.inet_aton(ip)
                sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
                self._joined_ips.add(ip)
            except OSError:
                pass
        # Drop stale IPs so reconnecting to a network re-joins cleanly.
        self._joined_ips &= active_ips

    def _run_mdns_responder(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        self._mdns_sock = sock
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if hasattr(socket, "SO_REUSEPORT"):
                try:
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
                except OSError:
                    pass
            sock.bind(("", MDNS_PORT))
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 1)
            sock.settimeout(1.0)
            self._join_mdns_interfaces(sock)
        except OSError as exc:
            print(f"[discovery] mDNS responder disabled on UDP {MDNS_PORT}: {exc}")
            sock.close()
            return

        last_refresh = time.monotonic()
        while not self._stop.is_set():
            now = time.monotonic()
            if now - last_refresh >= 5.0:
                self._join_mdns_interfaces(sock)
                last_refresh = now

            try:
                data, addr = sock.recvfrom(4096)
            except socket.timeout:
                continue
            except OSError:
                break

            try:
                tx_id, _flags, questions = parse_dns_questions(data)
            except ValueError:
                continue
            if not questions:
                continue

            peer_ip, peer_port = addr[0], addr[1]
            ip = pick_best_ip_for_peer(peer_ip)
            if not ip:
                continue

            wants_unicast = peer_port != MDNS_PORT or any(
                (qclass & 0x8000) != 0 for _, _, qclass in questions
            )
            effective_tx = tx_id if peer_port != MDNS_PORT else 0
            response = build_mdns_response(
                tx_id=effective_tx,
                questions=questions,
                ip=ip,
                http_port=self.http_port,
                hostname=self.mdns_hostname,
            )
            if response is None:
                continue

            if wants_unicast:
                try:
                    sock.sendto(response, addr)
                except OSError:
                    pass
            if peer_port == MDNS_PORT:
                try:
                    sock.setsockopt(
                        socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(ip)
                    )
                    sock.sendto(response, (MDNS_ADDR, MDNS_PORT))
                except OSError:
                    pass


def print_startup_banner(http_port: int = 5000, mdns_hostname: str = DEFAULT_MDNS_HOSTNAME) -> None:
    """Print reachable DNS and LAN addresses when starting the server."""
    ips = [ip for ip, _ in get_local_ipv4_interfaces()]
    print(f"[discovery] DNS / mDNS hostname : http://{mdns_hostname}:{http_port}")
    if ips:
        urls = ", ".join(f"http://{ip}:{http_port}" for ip in ips)
        print(f"[discovery] Active LAN address(es): {urls}")
    print(
        f"[discovery] Auto-discovery active on mDNS ({MDNS_ADDR}:{MDNS_PORT}) "
        f"and UDP broadcast (:{DEFAULT_DISCOVERY_PORT})"
    )


if __name__ == "__main__":
    # Quick manual check: `python discovery.py`
    svc = DiscoveryService()
    svc.start()
    print_startup_banner()
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        svc.stop()

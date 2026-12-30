"""Independent AF_UNIX fixtures. No bwl-generated constants or codecs."""
import fcntl
import os
from pathlib import Path
import select
import socket
import struct
import subprocess
import sys
import time

work = Path(sys.argv[1])
address = str(work / 'display')


def words(*args):
    return struct.pack(f'={len(args)}I', *args)


def request(obj, opcode, *args, payload=b''):
    body = words(*args) + payload
    return words(obj, ((8 + len(body)) << 16) | opcode) + body


def read(s, n):
    data = b''
    while len(data) < n:
        part = s.recv(n - len(data))
        assert part, f'unexpected EOF after {len(data)}/{n} bytes'
        data += part
    return data


def event(s):
    obj, op, size = struct.unpack('=IHH', read(s, 8))
    assert size >= 8 and size % 4 == 0
    return obj, op, read(s, size - 8)


def expect(s, obj, op, payload=None):
    actual = event(s)
    assert actual[:2] == (obj, op), (obj, op, actual)
    if payload is not None:
        assert actual[2] == payload, actual
    return actual[2]


def done(s):
    assert len(expect(s, 3, 0)) == 4
    expect(s, 1, 1, words(3))  # delete_id follows done, before reuse


sync = request(1, 0, 3)


def registry(s):
    s.sendall(request(1, 1, 2) + sync)
    names = {}
    padded = False
    while True:
        obj, op, body = event(s)
        if obj == 3:
            assert op == 0 and len(body) == 4
            expect(s, 1, 1, words(3))
            break
        assert (obj, op) == (2, 0)
        name, n = struct.unpack_from('=II', body)
        assert n and len(body) == 12 + n + (-n % 4) and body[7+n] == 0
        iface = body[8:7+n].decode()
        pad = body[8+n:-4]
        padded |= bool(pad)
        assert not any(pad), f'{iface} nonzero padding: {pad.hex()}'
        names[iface] = name, int.from_bytes(body[-4:], 'little')
    assert padded and {'wl_compositor', 'wl_seat', 'wl_shm', 'xdg_wm_base'} <= names.keys()
    return names


def bind(names, interface, obj, version=1):
    text = interface.encode() + b'\0'
    tail = text + bytes(-len(text) % 4) + words(version, obj)
    return request(2, 0, names[interface][0], len(text), payload=tail)


def protocol_error(s, obj, code):
    body = expect(s, 1, 0)
    assert body[:8] == words(obj, code) and len(body) > 12, body
    assert s.recv(1) == b''


def fragments(s):
    for chunk in (sync[:3], sync[3:8], sync[8:-1]):
        s.sendall(chunk)
        assert not select.select([s], [], [], .03)[0], 'premature dispatch'
    s.sendall(sync[-1:])
    s.shutdown(socket.SHUT_WR)
    done(s)
    assert s.recv(1) == b''


def incomplete(s):
    fd = os.memfd_create('unclaimed')
    try:
        assert socket.send_fds(s, [sync[:-1]], [fd]) == 11
    finally:
        os.close(fd)
    wait_fds(2)  # accepted socket + queued SCM_RIGHTS duplicate
    s.shutdown(socket.SHUT_WR)
    assert s.recv(1) == b''


def short_writes(s):
    s.sendall(b''.join(request(1, 0, i) for i in range(2, 258)))
    for i in range(2, 258):
        assert len(expect(s, i, 0)) == 4
        expect(s, 1, 1, words(i))


def versions(s):
    names = registry(s)
    s.sendall(bind(names, 'wl_seat', 4) + sync)
    assert len(expect(s, 4, 0)) == 4
    done(s)  # v1 must not receive wl_seat.name
    s.sendall(bind(names, 'wl_seat', 5, names['wl_seat'][1] + 1))
    protocol_error(s, 2, 0)


def deletion(s):
    names = registry(s)
    s.sendall(bind(names, 'wl_compositor', 4))
    for _ in range(2):
        s.sendall(request(4, 0, 5) + request(5, 0) + sync)
        expect(s, 1, 1, words(5))
        done(s)


def pool(s, sealed=False, grow=False, retain=False):
    names = registry(s)
    s.sendall(bind(names, 'wl_shm', 4) + bind(names, 'wl_compositor', 5))
    assert {expect(s, 4, 0) for _ in range(4)} == {words(0), words(1), b"AB24", b"XB24"}
    fd = os.memfd_create('interop', os.MFD_ALLOW_SEALING)
    try:
        os.ftruncate(fd, 4096)
        if sealed:
            fcntl.fcntl(fd, fcntl.F_ADD_SEALS, fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK)
        create = request(4, 0, 6, 4096)
        assert socket.send_fds(s, [create], [fd]) == len(create)
        s.sendall(sync)
        done(s)
        if grow:
            os.ftruncate(fd, 8192)
    finally:
        os.close(fd)
    wait_fds(2)
    if not retain:
        s.sendall(request(6, 2, 8192))
        if not grow:
            protocol_error(s, 6, 2)  # WL_SHM_ERROR_INVALID_FD
            return
    offset = 4096 if grow else 0
    s.sendall(request(6, 0, 7, offset, 32, 32, 128, 0) + request(6, 1))
    expect(s, 1, 1, words(6))
    if retain:
        s.sendall(request(5, 0, 8) + request(8, 1, 7, 0, 0) + request(8, 6))
    s.sendall(request(7, 0) + sync)
    expect(s, 1, 1, words(7))
    done(s)
    wait_fds(2 if retain else 1)


def wait_fds(delta):
    deadline = time.monotonic() + 2
    while True:
        assert server.poll() is None, f'server exited {server.returncode}'
        actual = len(os.listdir(fd_dir)) - baseline
        if actual == delta:
            return
        assert time.monotonic() < deadline, f'server FD delta {actual}, expected {delta}'
        time.sleep(.005)


cases = [
    ('raw: registry strings zero padding', registry),
    ('raw: incomplete header/body, final byte then EOF', fragments),
    ('raw: EOF mid-frame, unclaimed SCM_RIGHTS cleanup', incomplete),
    ('raw: five-byte short writes, 256 ordered callbacks', short_writes),
    ('raw: wl_seat v1 event gating and overbind rejection', versions),
    ('raw: surface destroy, wl_display.delete_id and ID reuse', deletion),
    ('raw: sealed SHM resize past EOF rejected', lambda s: pool(s, sealed=True)),
    ('raw: unsealed SHM resize past EOF rejected', pool),
    ('raw: unsealed file growth, resize, buffer and FD release', lambda s: pool(s, grow=True)),
    ('raw: retained buffer teardown on disconnect', lambda s: pool(s, retain=True)),
    ('stock: wl_display/registry/compositor/shm/seat, xdg_wm_base configure, commit/frame/release', None),
]

with subprocess.Popen([work / 'server', address], stdout=subprocess.PIPE) as server:
    try:
        assert select.select([server.stdout], [], [], 5)[0] and server.stdout.readline() == b'ready\n'
        fd_dir = f'/proc/{server.pid}/fd'
        baseline = len(os.listdir(fd_dir))
        for i, (name, test) in enumerate(cases, 1):
            try:
                if test is None:
                    subprocess.run([work / 'client', address], check=True, timeout=5)
                else:
                    with socket.socket(socket.AF_UNIX) as sock:
                        sock.settimeout(2)
                        sock.connect(address)
                        test(sock)
                wait_fds(0)
            except Exception as e:
                print(f'FAIL {i:02} {name}: {type(e).__name__}: {e}')
                raise
            print(f'PASS {i:02} {name}')
    finally:
        server.kill()

address = str(work / 'seats-display')
with subprocess.Popen([work / 'seats_server', address], stdout=subprocess.PIPE) as server:
    try:
        assert select.select([server.stdout], [], [], 5)[0] and server.stdout.readline() == b'ready\n'
        fd_dir = f'/proc/{server.pid}/fd'
        baseline = len(os.listdir(fd_dir))
        for mode in ('exercise', 'reconnect'):
            subprocess.run([work / 'seats_client', address, mode], check=True, timeout=5)
            wait_fds(0)
        print(f'PASS {len(cases)+1:02} stock: three seats on one display, phases 1-8 including reconnect')
        subprocess.run([work / 'seats_client', address, 'grants'], check=True, timeout=5)
        wait_fds(0)
        print(f'PASS {len(cases)+2:02} stock: disjoint grants on one surface, silent refusal and independent releases')
    finally:
        server.kill()

recycling = [
    (100000, 'selection churn, both MIME events and alternating IDs'),
    (1000, 'destroy previous offer during data_offer, no discarded events'),
    (0, 'output manager v2 hotplug, 16 distinct head and mode IDs'),
]
for i, (count, name) in enumerate(recycling, len(cases)+3):
    address = str(work / f'recycle-{i}')
    args = [address, str(count)]
    with subprocess.Popen([work / 'recycle_server', *args], stdout=subprocess.PIPE) as server:
        try:
            assert select.select([server.stdout], [], [], 5)[0] and server.stdout.readline() == b'ready\n'
            fd_dir = f'/proc/{server.pid}/fd'
            baseline = len(os.listdir(fd_dir))
            cmd = [work / 'recycle_client', *args]
            if count == 1000:
                result = subprocess.run(cmd, env=dict(os.environ, WAYLAND_DEBUG='client'),
                                        stderr=subprocess.PIPE, timeout=10)
                trace = result.stderr
                assert result.returncode == 0 and trace.count(b'.data_offer(') == count, trace[-1024:]
                assert b'discarded' not in trace.lower(), [line for line in trace.splitlines() if b"discarded" in line.lower()][:3]
            else:
                subprocess.run(cmd, check=True, timeout=60)
            wait_fds(0)
            print(f'PASS {i:02} stock: {name}')
        finally:
            server.kill()

total = len(cases)+2+len(recycling)
print(f'{total}/{total} passed; server FD delta 0 after every case')

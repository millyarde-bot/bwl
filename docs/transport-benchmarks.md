# Transport benchmarks

## Reproduce

From the repository root on Linux, choose an allowed CPU (9 here):

```sh
TMPDIR=/tmp BLOOD_TOOLCHAIN=local nix develop --accept-flake-config -c \
    taskset -c 9 bash scripts/bench-transport.sh > transport.tsv
```

No arguments runs every scenario. Append one numeric ID or two for an inclusive
range. The script stages the working tree's Blood sources, lockfile, generated
protocols and C shim in a temporary directory, builds with `--release`, and
runs each ID in a fresh process. The template is not part of the library or
its test discovery. No display is needed. The server cases use a temporary
Unix socket, so keep TMPDIR short. Hardware instruction counts need user perf
event access; zero means unavailable. Do not enable runtime scrubbing to time
release code.

Each process runs two passes on real AF_UNIX sockets. Join the TSV rows on
name and divide totals by ops. Use the **time** pass for elapsed ns, user
instructions, heap allocations and cumulative allocated bytes. These include
peer work inside the measured loop, not just the server. Use the **count**
pass for SocketIo calls, including would-block attempts, bytes, descriptors
and closes. Peer calls and poll waits are outside those counters. Floor cases
bypass SocketIo; do not infer zero syscalls from their raw columns. The
ConnBuf RX driver drains through one extra EAGAIN per turn or fragment;
subtract recv_again from recv_calls for reads returning data.

The runtime's copies counter is not a payload-byte count. For ConnBuf RX,
model/payload estimates bytes copied per payload byte: each append plus the
unconsumed tail moved when the head is nonzero. It excludes allocator moves,
kernel copies and decoding. Update this model if the receive path changes.
TX payload copies are not instrumented. The queue rows' time-pass note is RSS
growth in bytes, first-flush note is bytes accepted, stuck server note is
pending bytes and idle note is client count. Payload in the slow rows counts
the entire drain, even when timing only one phase.

## Baseline: bf70417 plus the queue_bytes contract and harness

Blood 0.0.26 (#9278c48e), Linux 7.3.4, Ryzen 9 9950X, CPU 9. Five runs;
minimum elapsed time and median of each other metric. Wall time varied with
host load. Compare interleaved runs on the same core, prioritizing syscall
and allocation counts and instructions. Even instructions varied for the
64-client server (58,259 to 60,894 per step).

Units are events for pointer TX, globals for registry TX, messages for RX and
FD TX, turns for fragmented TX and slow drain, events for slow queue, flushes
for first/stuck flush, and steps for server step rows. One turn reads at most
4,096 bytes on the slow and fragmented TX paths, including a final empty turn.
The maximum message is 65,532 bytes. Counts below are per unit except ops
(total) and RX copy ratio. Again combines send and receive would-block calls.
Small amortized values round to zero; a dash means not measured here.

```tsv
id	scenario	ops	send	recv	again	close	RXcopy	allocs	heapB	inst:u	ns
0	ptr_tx k=2 per-event	400000	1	0	0	0	-	2	528	851	616.3
1	ptr_tx k=2 one-writer	400000	0.5	0	0	0	-	1	264	510	306.7
2	ptr_tx k=2 floor	400000	-	-	-	-	-	0	0	175	283.2
3	ptr_tx k=16 per-event	800000	1	0	0	0	-	2	528	802	603.6
4	ptr_tx k=16 one-writer	800000	0.0625	0	0	0	-	0.125	33	143	44.9
5	ptr_tx k=16 floor	800000	-	-	-	-	-	0	0	101	45.7
6	registry_tx 60 one-writer (current)	1200000	0.0167	0	0	0	-	0.1	137.33	445	39.4
7	registry_tx 60 per-event	1200000	1	0	0	0	-	2	528	1135	640.7
8	registry_tx 60 floor	1200000	-	-	-	-	-	0	0	406	34.4
9	ptr_rx 2msg/recv connbuf	400000	0	1	0.5	0	1	0	0	483	482.2
10	ptr_rx 2msg/recv floor	400000	-	-	-	-	-	0	0	312	476.3
11	registry_rx 60 binds connbuf	1200000	0	0.0333	0.0167	0	1	0	0	154	23.9
12	registry_rx 60 binds floor	1200000	-	-	-	-	-	0	0	62	18.9
13	frag_rx 64K whole connbuf	4000	0	5	1	0	1	0.0008	28.68	5032	5738.2
14	frag_rx 64K whole floor	4000	-	-	-	-	-	0	0	1031	4744.9
15	frag_rx 64K in 4096 connbuf	4000	0	32	16	0	1	0.0013	31.75	15043	21004.7
16	frag_rx 64K in 4096 floor	4000	-	-	-	-	-	0	0	7880	19809.5
17	frag_rx 64K in 256 connbuf	1000	0	512	256	0	1	0.009	130.89	188552	250964.3
18	frag_rx 64K in 256 floor	1000	-	-	-	-	-	0	0	125001	242542.5
19	frag_rx 12B+64K straddle connbuf	8000	0	3.5	1	0	1.2498	0.0004	14.34	3368	3507.7
20	frag_rx 12B+64K straddle floor	8000	-	-	-	-	-	0	0	788	2953.2
21	frag_tx 16x64K sip 4096 connbuf	5140	0.8949	0	0.7821	0	-	0.0628	4080.58	561	670.8
22	frag_tx 16x64K sip 4096 floor	5140	-	-	-	-	-	0	0	286	492.9
23	fd_tx k=1 per-event	100000	1	0	0	1	-	3	560	1638	1819
24	fd_tx k=1 floor	100000	-	-	-	-	-	0	0	859	1667.1
25	fd_tx k=8 per-event	200000	1	0	0	1	-	3	560	1399	1567.7
26	fd_tx k=8 one-writer	200000	0.125	0	0	1	-	0.5	78	502	531.2
27	fd_tx k=8 floor	200000	-	-	-	-	-	0	0	367	493.3
28	fd_rx 8fd batched connbuf	200000	0	0.25	0.125	1	1	0	0	314	297.1
29	fd_rx 8fd batched floor	200000	-	-	-	-	-	0	0	182	283
30	fd_rx 8fd unbatched connbuf	200000	0	1.125	0.125	1	1	0	0	816	1207.8
31	fd_rx 8fd unbatched floor	200000	-	-	-	-	-	0	0	521	1183.2
32	slow queue 1MiB per-event	52428	0	0	0	0	-	2.0003	648	760	120.1
33	slow queue 1MiB one-writer	52428	0	0	0	0	-	0.0003	40.01	159	10.3
34	slow first-flush per-event	1	279	0	1	0	-	0	0	64915	215472
35	slow first-flush one-writer	1	2	0	1	0	-	0	0	677	38513
36	slow stuck flush x100k	100000	1	0	1	0	-	0	0	205	141.3
37	slow drain sip 4096 per-event	257	203.9066	0	0.9883	0	-	0	0	109251	136183.7
38	slow drain sip 4096 one-writer	257	0.8872	0	0.7977	0	-	0	0	323	644.9
39	srv registry_rx 60 binds	1200000	0	0.0167	0	0	-	0.0167	0.54	506	58.8
40	srv step, stuck client	100000	1	0	1	0	-	1	32	1078	343.7
41	srv step, idle client	100000	0	0	0	0	-	1	32	905	140.7
42	srv ptr_tx k=2 per-event	400000	1	0	0	0	-	2.5	544	1765	931.4
43	srv ptr_tx k=2 one-writer	400000	0.5	0	0	0	-	1.5	280	1228	607.8
44	srv step, 64 idle clients	100000	0	0	0	0	-	1	520	59713	6603
45	ptr_tx k=16 reused per-event	800000	1	0	0	0	-	1	264	627	599.2
46	srv ptr_tx k=2 reused per-event	400000	1	0	0	0	-	1.5	280	1548	908.7
```

The per-event and one-writer rows exercise different caller behavior on the
same transport. They are **not** before/after results. In particular, row 26
batches all eight descriptors at byte zero, unlike row 25's eight distinct
batches. Keep row 25's placement when optimizing. Rows 45 and 46 reuse one
writer while retaining one enqueue per event. Compare them separately from
rows 3 and 42, which construct a fresh writer each time.

The 52,428-event backlog (1,048,560 bytes) grew RSS by 16,850,944 bytes
per-event versus 1,122,304 with one writer. The first flush accepted 5,560
versus 219,264 bytes. Draining the rest took 52,404 versus 228 sends over
257 turns. On RX only the straddled pair added appreciable compaction. These
measurements motivate coalescing TX without changing descriptor positions;
they do not establish a benefit from a receive ring.

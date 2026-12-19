# Chapter 13: The `steel_net` Engine *(Roadmap Pattern)*

> **Status on `v0.0.4`:** `steel_net` is a **planned standard-library module on the roadmap** (`steel/` on `v0.0.4` includes `arena`, `slice`, `hash`, `sym_table`, `vec`, `bitset`, `os_linux`, `sys`, `stream`, `elf_packager`, `obj_packager`, and `mtlc`, with no `steel_net.sinc` module yet). The patterns below compile today using built-in **Constant Lenses** and **`:N@` handles**.

Network packet headers can be read directly in SINC without copying buffers:

```sinc
// Word offsets for packet header fields
const IP_DST   = 4;
const TCP_PORT = 8;

fn route_packet(packet:64@) [
    // Verify packet destination using constant lenses (pure read on :64@ handle)
    dst_ip    = packet.IP_DST;
    dest_port = packet.TCP_PORT;
    ret dst_ip + dest_port;
]
```

Network protocols often incur copy overhead when decoding into data structures. In SINC, packets are passed as disjoint handles (`packet:64@`), querying headers at fixed offsets with zero memory copying.

---

## Zero-Copy Packet Parsing Pattern

When a packet slab is exposed via raw memory (`arena~` or `steel_sys` syscall buffers), you wrap it in a bounded `:N@` handle and query fields via constant lenses:

```sinc
const TCP_DPORT = 9;

fn get_dport(packet:16@) [
    // Read 64-bit value at word offset 9 (bytes 72..79, proven < 16 words)
    ret packet.TCP_DPORT;
]
```

Because `TCP_DPORT` is a compile-time constant (`9 < 16`), `packet.TCP_DPORT` is compiled directly into a single hardware load instruction with zero runtime checks:

```assembly
mov rax, [rcx + 72]
```

Note that constant lenses step in **8-byte words** ($9 \times 8 = 72$ bytes); sub-word/byte fields in raw network frames use scaled byte indexing (`packet@1[offset]`).

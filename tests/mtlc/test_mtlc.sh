#!/usr/bin/env bash
# =============================================================================
# tests/mtlc/test_mtlc.sh
# MTLC (More Threads Less Cores) Phase B Canonical 5-Role Tile Suite
# =============================================================================
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SINC="$ROOT_DIR/bin/sinc"
PACKAGER="$ROOT_DIR/bin/packager_bin"
LIT="$ROOT_DIR/bin/lit.elf"

BUILD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/sinc_mtlc_test_XXXXXX")
trap 'rm -rf "$BUILD_DIR"' EXIT

PASS=0
FAIL=0

check_exit() {
    local name="$1"
    local expect="$2"
    shift 2

    set +e
    local out
    out=$("$@" 2>&1)
    local got=$?
    set -e

    if [ "$got" -eq "$expect" ]; then
        printf '[PASS] %-64s (Exit %d)\n' "$name" "$got"
        PASS=$((PASS + 1))
    else
        printf '[FAIL] %-64s (Expected %d, got %d)\n' "$name" "$expect" "$got"
        [ -n "$out" ] && printf '       Output: %s\n' "$out"
        FAIL=$((FAIL + 1))
    fi
}

echo "=== S.T.E.E.L. MTLC (MORE THREADS LESS CORES) PHASE B SUITE ==="

# Worker compiles directly as a pure compute kernel (zero steel/ concatenation!)
"$SINC" "$ROOT_DIR/tests/mtlc/mtlc_worker.sinc" "$BUILD_DIR/mtlc_worker.safe"
WORKER_SZ=$(wc -c < "$BUILD_DIR/mtlc_worker.safe")
if [ "$WORKER_SZ" -lt 1024 ]; then
    printf '[PASS] %-64s (%d B)\n' "Worker Size Gate: Zero-boilerplate compute .safe (<1 KB)" "$WORKER_SZ"
    PASS=$((PASS + 1))
else
    printf '[FAIL] %-64s (%d B >= 1024)\n' "Worker Size Gate: Zero-boilerplate compute .safe (<1 KB)" "$WORKER_SZ"
    FAIL=$((FAIL + 1))
fi

cat "$ROOT_DIR/steel/sys/sys.sinc" \
    "$ROOT_DIR/steel/sys/arena.sinc" \
    "$ROOT_DIR/steel/sys/thunk_emitter.sinc" \
    "$ROOT_DIR/steel/data/mtlc.sinc" \
    "$ROOT_DIR/steel/sys/mtlc.sinc" \
    "$ROOT_DIR/steel/sys/mtlc_core.sinc" \
    "$ROOT_DIR/tests/mtlc/mtlc_host.sinc" > "$BUILD_DIR/mtlc_host_full.sinc"

"$SINC" "$BUILD_DIR/mtlc_host_full.sinc" "$BUILD_DIR/mtlc_host.safe"
"$PACKAGER" "$BUILD_DIR/mtlc_host.safe" "$BUILD_DIR/mtlc_host.elf"
chmod +x "$BUILD_DIR/mtlc_host.elf"

# Discover actual hardware SMT pairs on host for portable taskset tests
read -r P0_S0 P0_S1 P1_S0 P1_S1 <<EOF
$(python3 -c '
import glob
pairs = []
seen = set()
for p in sorted(glob.glob("/sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list"),
                key=lambda x: int(x.split("/cpu")[2].split("/")[0])):
    txt = open(p).read().strip()
    vals = []
    for part in txt.split(","):
        if "-" in part:
            a, b = map(int, part.split("-"))
            vals.extend(range(a, b + 1))
        elif part:
            vals.append(int(part))
    if len(vals) == 2 and vals[0] not in seen:
        pairs.append(vals)
        seen.update(vals)
if len(pairs) >= 2:
    print(pairs[0][0], pairs[0][1], pairs[1][0], pairs[1][1])
elif len(pairs) == 1:
    print(pairs[0][0], pairs[0][1], pairs[0][0], pairs[0][1])
else:
    print("-1 -1 -1 -1")
')
EOF

# Topology & Subset Affinity Gates
check_exit "Gate 1: Natural SMT topology discovery + burst self-check" 0 "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe"

if [ "$P0_S0" != "-1" ]; then
    check_exit "Gate 2: Fail-fast on unpaired 1-CPU affinity ($P0_S0)" 13 taskset -c "$P0_S0" "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe"
    check_exit "Gate 3: Valid 1c/2t subset ($P0_S0,$P0_S1)" 0 taskset -c "${P0_S0},${P0_S1}" "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe" 1

    if [ "$P1_S0" != "$P0_S0" ]; then
        check_exit "Gate 4: Fail-fast on mismatched cores ($P0_S0,$P1_S0)" 13 taskset -c "${P0_S0},${P1_S0}" "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe"
        check_exit "Gate 5: Fail-fast on 3-CPU partial core (${P0_S0},${P0_S1},${P1_S0})" 13 taskset -c "${P0_S0},${P0_S1},${P1_S0}" "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe"
        check_exit "Gate 6: Valid 2c/4t subset (${P0_S0},${P0_S1},${P1_S0},${P1_S1})" 0 taskset -c "${P0_S0},${P0_S1},${P1_S0},${P1_S1}" "$BUILD_DIR/mtlc_host.elf" s "$BUILD_DIR/mtlc_worker.safe" 2
        check_exit "Gate 7: Full MTLC lifecycle on 2c/4t subset (exit 42)" 42 taskset -c "${P0_S0},${P0_S1},${P1_S0},${P1_S1}" "$BUILD_DIR/mtlc_host.elf" r "$BUILD_DIR/mtlc_worker.safe"
    fi
fi

# Nested Pool Fail-Fast + Affinity / Single-Thread Teardown Audit
check_exit "Gate 8: Nested mtlc_create! fail-fast + mask/thread restore" 42 "$BUILD_DIR/mtlc_host.elf" n "$BUILD_DIR/mtlc_worker.safe"

# Bounded .safe v2 Loader Fail-Hard Boundary Gates (9 cases)
mkdir -p "$BUILD_DIR/bad_safe"
python3 - "$BUILD_DIR/mtlc_worker.safe" "$BUILD_DIR/bad_safe" << 'EOF'
import os, struct, sys
valid = open(sys.argv[1], "rb").read()
out = sys.argv[2]
cases = {
    "empty_0B": b"",
    "bad_magic": b"NOPE" + valid[4:],
    "bad_ver": valid[:4] + struct.pack("<I", 1) + valid[8:],
    "code_len_0": valid[:8] + struct.pack("<Q", 0) + valid[16:],
    "code_len_gt_16M": valid[:8] + struct.pack("<Q", 32 * 1024 * 1024) + valid[16:],
    "main_off_oob": valid[:16] + struct.pack("<Q", 999999) + valid[24:],
    "bad_align": valid[:24] + struct.pack("<Q", 16) + valid[32:],
    "truncated_body": valid[:-16],
}
for name, blob in cases.items():
    open(os.path.join(out, f"{name}.safe"), "wb").write(blob)
EOF
check_exit "Loader Gate 1: Reject missing worker .safe path" 45 "$BUILD_DIR/mtlc_host.elf" l "$BUILD_DIR/bad_safe/missing.safe"
for bad_name in empty_0B bad_magic bad_ver code_len_0 code_len_gt_16M main_off_oob bad_align truncated_body; do
    check_exit "Loader Gate ($bad_name): Fail-hard reject" 45 "$BUILD_DIR/mtlc_host.elf" l "$BUILD_DIR/bad_safe/${bad_name}.safe"
done

# Phase B Certificate Enforcement Gates (Loader Exit 45)
printf 'fn main!(out:512@, s) [ raw [ p:512@ = s; p@[0] = 1; ] ret 0; ]\n' > "$BUILD_DIR/c_raw.sinc"
printf 'extern fn getpid!();\nfn main!(out:512@) [ ret getpid!(); ]\n' > "$BUILD_DIR/c_ext.sinc"
printf 'fn main!(out:512@, in0:512@) [ in0@[0] = 1; ret 0; ]\n' > "$BUILD_DIR/c_win0.sinc"
printf 'fn main!(out:510@) [ out@[0] = 1; ret 0; ]\n' > "$BUILD_DIR/c_unaligned.sinc"
printf 'fn main!(out) [ out@[0] = 1; ret 0; ]\n' > "$BUILD_DIR/c_scalar_ptr.sinc"
printf 'fn main!(a, b, c, d, e, f) [ ret a + f; ]\n' > "$BUILD_DIR/c_6params.sinc"
printf 'fn main!() [ ret 0; ]\n' > "$BUILD_DIR/c_0params.sinc"
printf 'fn main!(out:512@) [ ret 0; ]\n' > "$BUILD_DIR/c_1param.sinc"
printf 'fn main!(out:512@, a:512@, b:512@, c) [ ret 0; ]\n' > "$BUILD_DIR/c_4params.sinc"
printf 'fn main!(out, in0:4096@, in1, shared, scalar) [ s = 0; loop (i:4096 = 0 .. 4096) [ s = s + in0@[i]; ] ret s; ]\n' > "$BUILD_DIR/ro_reduce.sinc"

for cname in c_raw c_ext c_win0 c_unaligned c_scalar_ptr c_6params c_0params c_1param c_4params; do
    "$SINC" "$BUILD_DIR/${cname}.sinc" "$BUILD_DIR/${cname}.safe"
    check_exit "Certificate Gate ($cname): Fail-hard Exit 45" 45 "$BUILD_DIR/mtlc_host.elf" l "$BUILD_DIR/${cname}.safe"
done

# Dispatch Runtime Bounds / Alignment / Disjointness & RO-Reduce Gates
check_exit "Runtime Gate (n_words < W*cap0): Fail-hard Exit 45" 45 "$BUILD_DIR/mtlc_host.elf" b "$BUILD_DIR/mtlc_worker.safe"
check_exit "Runtime Gate ((out & 63) != 0): Fail-hard Exit 45" 45 "$BUILD_DIR/mtlc_host.elf" a "$BUILD_DIR/mtlc_worker.safe"
check_exit "Runtime Gate (host raw alias overlap): Fail-hard Exit 45" 45 "$BUILD_DIR/mtlc_host.elf" o "$BUILD_DIR/mtlc_worker.safe"
"$SINC" "$BUILD_DIR/ro_reduce.sinc" "$BUILD_DIR/ro_reduce.safe"
check_exit "RO Reduce Gate (write_mask==0, out=0): Parity Exit 0" 0 "$BUILD_DIR/mtlc_host.elf" z "$BUILD_DIR/ro_reduce.safe"

# Intra-Thread & Host Compile-Time Trinity Safety Gates
printf 'fn bad(p) [\n    p@[0] = 1;\n    ret 0;\n]\nfn main() [ ret 0; ]\n' > "$BUILD_DIR/tr_pure_store.sinc"
printf 'fn imp!(x) [ ret x; ]\nfn bad(x) [\n    ret imp!(x);\n]\nfn main() [ ret 0; ]\n' > "$BUILD_DIR/tr_pure_call.sinc"
printf 'extern fn mmap!();\nfn eat!(b~:64@) [ ret b@[0]; ]\nfn main!() [\n    raw_p = mmap!(0, 4096, 3, 34, -1, 0);\n    if (raw_p < 1) [\n        ret 1;\n    ]\n    raw [\n        x:64@ = raw_p;\n    ]\n    a = eat!(x~);\n    b = eat!(x~);\n    ret a + b;\n]\n' > "$BUILD_DIR/tr_linear.sinc"
printf 'fn bad!(b:512@) [\n    b@[512] = 7;\n    ret 0;\n]\nfn main() [ ret 0; ]\n' > "$BUILD_DIR/tr_bounds.sinc"
cat "$ROOT_DIR/steel/sys/sys.sinc" \
    "$ROOT_DIR/steel/sys/arena.sinc" \
    "$ROOT_DIR/steel/sys/thunk_emitter.sinc" \
    "$ROOT_DIR/steel/data/mtlc.sinc" \
    "$ROOT_DIR/steel/sys/mtlc.sinc" \
    "$ROOT_DIR/steel/sys/mtlc_core.sinc" > "$BUILD_DIR/tr_host_alias.sinc"
cat << 'EOF' >> "$BUILD_DIR/tr_host_alias.sinc"
fn main!() [
    m = sys_mmap_dyn!(65536);
    raw [ p:8192@ = m; ]
    hdr = mtlc_create!(0, 0);
    ret mtlc_run!(hdr, p, p, 0, 0, 0, 8192);
]
EOF

check_exit "Trinity Gate 1: Reject store mutation inside pure fn (Exit 14)" 14 "$SINC" "$BUILD_DIR/tr_pure_store.sinc" "$BUILD_DIR/tr1.safe"
check_exit "Trinity Gate 2: Reject impure call inside pure fn (Exit 5)" 5 "$SINC" "$BUILD_DIR/tr_pure_call.sinc" "$BUILD_DIR/tr2.safe"
check_exit "Trinity Gate 3: Reject linear resource double-consume (Exit 8)" 8 "$SINC" "$BUILD_DIR/tr_linear.sinc" "$BUILD_DIR/tr3.safe"
check_exit "Trinity Gate 4: Reject :512 OOB write at compile time (Exit 15)" 15 "$SINC" "$BUILD_DIR/tr_bounds.sinc" "$BUILD_DIR/tr4.safe"
check_exit "Host Alias Gate: Reject duplicate handle mtlc_run!(p, p) (Exit 8)" 8 "$SINC" "$BUILD_DIR/tr_host_alias.sinc" "$BUILD_DIR/tr5.safe"

# Disassembly Gate: verify loop reload of DONE (0x28) & RES/PAIR_SUM store order before DONE
if python3 - "$BUILD_DIR/mtlc_host_full.sinc" "$BUILD_DIR/mtlc_host.safe" "$BUILD_DIR/host_code.bin" << 'EOF'
import subprocess, sys
src_p, safe_p, bin_p = sys.argv[1:]
fns = [l.strip().split("(")[0][3:] for l in open(src_p) if l.strip().startswith("fn ")]
open(bin_p, "wb").write(open(safe_p, "rb").read()[64:])
lines = subprocess.check_output(["objdump", "-D", "-b", "binary", "-m", "i386:x86-64", bin_p], text=True).splitlines()
pros = [i for i, l in enumerate(lines) if "push   %rbp" in l and i + 1 < len(lines) and "mov    %rsp,%rbp" in lines[i + 1]]
assert len(fns) == len(pros), f"fn/prologue mismatch: {len(fns)} != {len(pros)}"
def body(name):
    idx = fns.index(name)
    return lines[pros[idx]:(pros[idx + 1] if idx + 1 < len(pros) else len(lines))]
w_wait = "\n".join(body("mtlc_wait_slot_done!"))
assert "0x28(%r11)" in w_wait or "0x28(%" in w_wait, "missing DONE reload in mtlc_wait_slot_done!"
assert "jl " in w_wait or "jl\t" in w_wait, "missing poll back-edge in mtlc_wait_slot_done!"
w_done = body("mtlc_worker_done!")
st_res = [i for i, l in enumerate(w_done) if ",0x30(%" in l]
st_pair = [i for i, l in enumerate(w_done) if ",0x38(%" in l]
st_done = [i for i, l in enumerate(w_done) if ",0x28(%" in l]
assert st_res and st_pair and st_done, "missing expected slot store displacements in mtlc_worker_done!"
assert max(st_res) < min(st_done) and max(st_pair) < min(st_done), "RES/PAIR_SUM must precede DONE store!"
EOF
then
    printf '[PASS] %-64s (Verified)\n' "Disassembly Gate: TSO RES/PAIR_SUM->DONE order & poll reload"
    PASS=$((PASS + 1))
else
    printf '[FAIL] %-64s\n' "Disassembly Gate: TSO RES/PAIR_SUM->DONE order & poll reload"
    FAIL=$((FAIL + 1))
fi

# Full Host Stress & LIT Hosted Execution
check_exit "Stress Gate: Triad/L2 parity, 500x compute, 1000x burst, 200x chaos" 42 "$BUILD_DIR/mtlc_host.elf" r "$BUILD_DIR/mtlc_worker.safe"
check_exit "Hosted Gate: LIT-hosted MTLC .safe execution (exit 42)" 42 "$LIT" "$BUILD_DIR/mtlc_host.safe" r "$BUILD_DIR/mtlc_worker.safe"

echo "=== MTLC PHASE B RESULTS: $PASS passed, $FAIL failed ==="
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi

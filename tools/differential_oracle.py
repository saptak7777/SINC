#!/usr/bin/env python3
import os
import subprocess
import sys
import tempfile
import random

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def find_bin(name):
    bin_path = os.path.join(ROOT_DIR, "bin", name)
    if os.path.isfile(bin_path):
        return bin_path
    return os.path.join(ROOT_DIR, name)

SINC_BIN = find_bin("sinc")
PACKAGER_BIN = find_bin("packager_bin")

if not os.path.isfile(SINC_BIN) or not os.path.isfile(PACKAGER_BIN):
    print("Error: sinc.elf or packager_bin missing.", file=sys.stderr)
    sys.exit(1)

# Expressions to test differentially against GCC
# All variables a, b, c, d, e, f, g will be provided dynamically via runtime helpers.
STRUCTURED_EXPRESSIONS = [
    # Basic operator precedence
    "a + b * c",
    "(a + b) * c",
    "a * b + c * d",
    "a - b - c - d",
    "(a - b) - (c - d)",
    "a * b / c + d",
    "a + b / c * d",
    
    # Shifts and arithmetic
    "a << (b + c)",
    "(a << b) + c",
    "a >> (b & 3)",
    "(a + b) >> c",
    
    # Bitwise operators
    "a | b & c",
    "(a | b) & c",
    "a ^ b | c & d",
    "(a ^ b) | (c & d)",
    "a & b ^ c | d",
    
    # Deep compound expressions
    "((a * b + c) >> 2) ^ (d + e * f)",
    "(a & 15) * (b & 7) + (c & 31)",
    "(a + b + c + d + e) & 255",
    "((a << 3) + (b << 2) + c) / d",
    "((a ^ b) + (c & d)) - ((e | f) / g)",
    "(a * b - c * d) + (e * f - g)",
    "((a + b) * (c + d)) / ((e + f) | 1)",
    "(a & b) | (c ^ d) + (e >> 1)",
    "a * a + b * b + c * c",
    "(a - b) * (c - d) + (e - f) * g",
    "((a | b) & (c | d)) ^ ((e & f) | g)",
    "((a * 3 + b * 5) / (c | 1)) & 255",

    # Negation & Power-of-2 Multiplications
    "-a + b",
    "-(a * b) + c",
    "a * 2 + b * 2",
    "((a * 2) + b) * 2 - c",
    "-(a - b) - (-c)",
    "((a * 2 + b * 4) / ((c | 1) * 2)) & 255",
]

def generate_sinc_source(expr, var_values):
    lines = [
        "fn helper(x) [",
        "    sum = 0;",
        "    loop (i:5 = 0 .. 1) [",
        "        sum = sum + x;",
        "    ]",
        "    ret sum;",
        "]",
        "",
        "fn main() [",
    ]
    for var, val in var_values.items():
        lines.append(f"    {var} = helper({val});")
    lines.append(f"    res = ({expr}) & 255;")
    lines.append("    ret res;")
    lines.append("]")
    return "\n".join(lines) + "\n"

def generate_c_source(expr, var_values):
    lines = [
        "#include <stdint.h>",
        "static volatile int64_t v_helper(int64_t x) { return x; }",
        "int main(void) {",
    ]
    for var, val in var_values.items():
        lines.append(f"    int64_t {var} = v_helper({val});")
    lines.append(f"    int64_t res = ({expr}) & 255;")
    lines.append("    return (int)(res & 255);")
    lines.append("}")
    return "\n".join(lines) + "\n"

def compile_and_compare(test_id, sinc_src, c_src, desc, work_dir):
    """Compile and run SINC and GCC versions of a test case, returning (ok, message)."""
    sinc_path = os.path.join(work_dir, f"test_{test_id}.sinc")
    safe_path = os.path.join(work_dir, f"test_{test_id}.safe")
    sinc_elf = os.path.join(work_dir, f"test_{test_id}_sinc.elf")
    c_path = os.path.join(work_dir, f"test_{test_id}.c")
    gcc_elf = os.path.join(work_dir, f"test_{test_id}_gcc.elf")

    with open(sinc_path, "w") as f:
        f.write(sinc_src)
    with open(c_path, "w") as f:
        f.write(c_src)

    res = subprocess.run([SINC_BIN, sinc_path, safe_path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if res.returncode != 0:
        return False, f"SINC compilation failed for: {desc}"

    res = subprocess.run([PACKAGER_BIN, safe_path, sinc_elf], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if res.returncode != 0:
        return False, f"Packager failed for: {desc}"

    os.chmod(sinc_elf, 0o755)

    res = subprocess.run(["gcc", "-O2", "-fwrapv", c_path, "-o", gcc_elf], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if res.returncode != 0:
        return False, f"GCC compilation failed for: {desc}"

    sinc_exit = subprocess.run([sinc_elf]).returncode & 255
    gcc_exit = subprocess.run([gcc_elf]).returncode & 255

    if sinc_exit != gcc_exit:
        return False, f"Mismatch in {desc}: SINC exit={sinc_exit}, GCC exit={gcc_exit}"

    return True, f"Match exit={sinc_exit}"

def run_differential_test(expr_id, expr, var_values, work_dir):
    sinc_src = generate_sinc_source(expr, var_values)
    c_src = generate_c_source(expr, var_values)
    return compile_and_compare(expr_id, sinc_src, c_src, f"{expr} (vars={var_values})", work_dir)

def generate_program_pair(rng):
    """Generate a deterministic (SINC, C) pair covering calls, ERLS hazards, spills, raw aliases, and AVX-512 shifts."""
    arr0 = [rng.randint(-400, -10) if i % 2 == 0 else rng.randint(1, 40) for i in range(24)]
    a0, b0, c0 = rng.randint(-20, 20), rng.randint(1, 15), rng.randint(2, 9)
    sh_c = rng.choice([0, 1, 2, 5, 7, 63])
    sh_dyn = rng.choice([0, 1, 2, 3, 5])
    er_c, er_a, er_x = rng.choice([0, 1]), rng.randint(-30, 30), rng.randint(-30, 30)
    ov_off = rng.choice([1, 2, 7])
    spill_vals = [rng.randint(-25, 25) or 1 for _ in range(16)]
    div_s = rng.choice([-7, -3, -2, 2, 3, 5, 7])

    ls = [
        "extern fn mmap!();",
        "fn mut_leaf(u, v, w) [",
        "    u = u + 2;",
        "    v = v - w;",
        "    if (u > v) [ ret u * 2 + w; ]",
        "    ret v + (u >> 1);",
        "]",
        "fn erls_mix(c, a, x) [",
        "    y = 3;",
        "    if (c != 0) [",
        "        x = a;",
        "        y = x + 5;",
        "    ]",
        "    if (c) [",
        "        c = 0;",
        "        y = y + 7;",
        "    ]",
        "    ret (x * 7 + y + c * 13) & 255;",
        "]",
        "fn dyn_val(x) [",
        "    s = 0;",
        "    loop (di:2 = 0 .. 1) [ s = x; ]",
        "    ret s;",
        "]",
        "fn raw_copy!(p, q) [",
        "    loop (ri:16 = 0 .. 16) [",
        "        q@[ri] = p@[ri] + 3;",
        "    ]",
        "    ret 0;",
        "]",
        "fn vec_kernel!(a:24@, b:24@, raw_buf, acc_in, k_sh, m1, m2) [",
        "    loop (i:24 = 0 .. 24) [",
        "        b@[i] = a@[i] + (i * m1) + acc_in;",
        "    ]",
        "    ov = 99;",
        "    loop (p:16 = 0 .. 16) [",
        "        ov = p * m2 + 1;",
        "        a@[p] = ov;",
        "    ]",
        f"    _ = raw_copy!(raw_buf, raw_buf + {ov_off * 8});",
        "    loop (si:16 = 0 .. 16) [",
        f"        a@[si] = (b@[si] >> {sh_c}) ^ ((a@[si] << k_sh) + (b@[si] >> k_sh));",
        "    ]",
        "    r = 0;",
        "    loop (o:16 = 0 .. 16) [",
        "        in_acc = 0;",
        "        loop (j:16 = 0 .. 16) [",
        "            in_acc = in_acc + b@[j] - (j * m2);",
        "        ]",
        "        r = r + in_acc + o + i;",
        "    ]",
        "    hi_chk = a@[0] ^ (a@[0] >> 56) ^ a@[15];",
        f"    ret (r + ov + a@[15] + b@[23] + hi_chk + raw_buf@[{15 + ov_off}]) & 255;",
        "]",
        "fn main!() [",
        "    raw [",
        "        a:24@ = mmap!(0, 4096, 3, 34, -1, 0);",
        "        b:24@ = mmap!(0, 4096, 3, 34, -1, 0);",
        "    ]",
        "    raw_buf = mmap!(0, 4096, 3, 34, -1, 0);",
    ]
    lc = [
        "#include <stdint.h>",
        "#include <stdlib.h>",
        "static int64_t mut_leaf(int64_t u, int64_t v, int64_t w) {",
        "    u = u + 2;",
        "    v = v - w;",
        "    if (u > v) return u * 2 + w;",
        "    return v + (u >> 1);",
        "}",
        "static int64_t erls_mix(int64_t c, int64_t a, int64_t x) {",
        "    int64_t y = 3;",
        "    if (c != 0) { x = a; y = x + 5; }",
        "    if (c) { c = 0; y = y + 7; }",
        "    return (x * 7 + y + c * 13) & 255;",
        "}",
        "__attribute__((noinline)) static int64_t dyn_val(int64_t x) { return x; }",
        "static void raw_copy(int64_t *p, int64_t *q) {",
        "    for (int64_t ri = 0; ri < 16; ri++) q[ri] = p[ri] + 3;",
        "}",
        "static int64_t vec_kernel(int64_t *a, int64_t *b, int64_t *raw_buf, int64_t acc_in, int64_t k_sh, int64_t m1, int64_t m2) {",
        "    int64_t i;",
        "    for (i = 0; i < 24; i++) b[i] = a[i] + (i * m1) + acc_in;",
        "    int64_t ov = 99;",
        "    for (int64_t p = 0; p < 16; p++) { ov = p * m2 + 1; a[p] = ov; }",
        f"    raw_copy(raw_buf, raw_buf + {ov_off});",
        "    for (int64_t si = 0; si < 16; si++) {",
        f"        int64_t shl_v = (int64_t)((uint64_t)a[si] << k_sh);",
        f"        a[si] = (b[si] >> {sh_c}) ^ (shl_v + (b[si] >> k_sh));",
        "    }",
        "    int64_t r = 0;",
        "    for (int64_t o = 0; o < 16; o++) {",
        "        int64_t in_acc = 0;",
        "        for (int64_t j = 0; j < 16; j++) in_acc = in_acc + b[j] - (j * m2);",
        "        r = r + in_acc + o + i;",
        "    }",
        "    int64_t hi_chk = a[0] ^ (a[0] >> 56) ^ a[15];",
        f"    return (r + ov + a[15] + b[23] + hi_chk + raw_buf[{15 + ov_off}]) & 255;",
        "}",
        "int main(void) {",
        "    int64_t *a = calloc(512, 8);",
        "    int64_t *b = calloc(512, 8);",
        "    int64_t *raw_buf = calloc(512, 8);",
    ]
    for i, v in enumerate(arr0):
        ls.append(f"    a@[{i}] = {v}; b@[{i}] = {v ^ 7}; raw_buf@[{i}] = {v};")
        lc.append(f"    a[{i}] = {v}; b[{i}] = {v ^ 7}; raw_buf[{i}] = {v};")
    ls += [f"    x = {a0}; y = {b0}; z = {c0}; acc = 3;"]
    lc += [f"    int64_t x = {a0}; int64_t y = {b0}; int64_t z = {c0}; int64_t acc = 3;"]

    for _ in range(6):
        kind = rng.choice(["arith", "div", "shift", "br", "call", "zero"])
        k = rng.randint(1, 7)
        if kind == "arith":
            op = rng.choice(["+", "-", "*", "&", "|", "^"])
            ls.append(f"    x = x {op} (y + {k});")
            lc.append(f"    x = x {op} (y + {k});")
        elif kind == "div":
            d = rng.randint(2, 6)
            ls.append(f"    y = (x / {d}) + {k};")
            lc.append(f"    y = (x / {d}) + {k};")
        elif kind == "shift":
            s = rng.randint(0, 3)
            ls.append(f"    x = x >> {s}; y = (y & 127) << {s};")
            lc.append(f"    x = x >> {s}; y = (y & 127) << {s};")
        elif kind == "br":
            cmpop = rng.choice(["<", ">", "==", "!="])
            ls.append(f"    if (x {cmpop} y) [ acc = acc + {k}; ] else [ acc = acc - {k}; ]")
            lc.append(f"    if (x {cmpop} y) {{ acc = acc + {k}; }} else {{ acc = acc - {k}; }}")
        elif kind == "call":
            ls.append(f"    acc = acc + mut_leaf(x, y, z + {k});")
            lc.append(f"    acc = acc + mut_leaf(x, y, z + {k});")
        elif kind == "zero":
            ls.append("    loop (zi:8 = 0 .. 0) [ x = 77; ]")
            lc.append("    for (int64_t zi = 0; zi < 0; zi++) { x = 77; }")

    for si, sv in enumerate(spill_vals):
        ls.append(f"    s{si} = dyn_val({sv});")
        lc.append(f"    int64_t s{si} = dyn_val({sv});")
    spill_sum = " + ".join(f"s{si}" for si in range(len(spill_vals)))
    m1, m2 = rng.randint(1, 5), rng.randint(1, 4)
    ls += [
        f"    sd = (s1 * 13) / dyn_val({div_s});",
        f"    er = erls_mix(dyn_val({er_c}), dyn_val({er_a}), dyn_val({er_x}));",
        f"    vk = vec_kernel!(a, b, raw_buf, acc, dyn_val({sh_dyn}), {m1}, {m2});",
        f"    ret (x + y + acc + ({spill_sum}) + sd + er + vk) & 255;",
        "]",
    ]
    lc += [
        f"    int64_t sd = (s1 * 13) / dyn_val({div_s});",
        f"    int64_t er = erls_mix(dyn_val({er_c}), dyn_val({er_a}), dyn_val({er_x}));",
        f"    int64_t vk = vec_kernel(a, b, raw_buf, acc, dyn_val({sh_dyn}), {m1}, {m2});",
        f"    return (int)((x + y + acc + ({spill_sum}) + sd + er + vk) & 255);",
        "}",
    ]
    return "\n".join(ls) + "\n", "\n".join(lc) + "\n"

def main():
    import argparse
    parser = argparse.ArgumentParser(description="Differential oracle testing: SINC vs GCC")
    parser.add_argument("--random-rounds", type=int, default=20, help="Number of random parameter rounds per expression")
    parser.add_argument("--program-rounds", type=int, default=20, help="Number of random multi-feature program fuzz rounds")
    parser.add_argument("--seed", type=int, default=1337, help="Deterministic RNG seed")
    args = parser.parse_args()

    random.seed(args.seed)
    prog_rng = random.Random(args.seed + 1)
    total = 0
    passed = 0

    print("Running differential oracle testing (SINC vs GCC)...")
    with tempfile.TemporaryDirectory(prefix="sinc_oracle_") as work_dir:
        for idx, expr in enumerate(STRUCTURED_EXPRESSIONS):
            vars_needed = sorted(list(set(c for c in expr if c in "abcdefg")))
            default_vals = {v: (i + 2) for i, v in enumerate(vars_needed)}
            for k in default_vals:
                if default_vals[k] == 0:
                    default_vals[k] = 1

            total += 1
            ok, msg = run_differential_test(f"{idx}_base", expr, default_vals, work_dir)
            if ok:
                passed += 1
            else:
                print(f"FAIL: {msg}")
                sys.exit(1)

            for r in range(args.random_rounds):
                rand_vals = {}
                for v in vars_needed:
                    rand_vals[v] = random.randint(1, 30)
                total += 1
                ok, msg = run_differential_test(f"{idx}_rnd_{r}", expr, rand_vals, work_dir)
                if ok:
                    passed += 1
                else:
                    print(f"FAIL: {msg}")
                    sys.exit(1)

        for p_idx in range(args.program_rounds):
            sinc_src, c_src = generate_program_pair(prog_rng)
            total += 1
            ok, msg = compile_and_compare(f"prog_{p_idx}", sinc_src, c_src, f"prog_round_{p_idx} (seed={args.seed})", work_dir)
            if ok:
                passed += 1
            else:
                print(f"FAIL: {msg}")
                sys.exit(1)

    print(f"Differential Oracle: {passed}/{total} tests passed with bitwise GCC parity.")

if __name__ == "__main__":
    main()

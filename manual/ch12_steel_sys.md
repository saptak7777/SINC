# Chapter 12: The `steel_sys` Engine & Bi-Directional FFI

The `steel_sys` engine governs SINC's interaction with the external execution environment, including operating system kernel syscalls and bi-directional **Foreign Function Interface (FFI)** boundaries with C, C++, Rust, and other native hosts.

---

## 1. The Hardware SPINE Calling Convention

Unlike traditional C compilers that conform to the System V AMD64 ABI (passing arguments in `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`), SINC uses its own high-throughput **SPINE ABI**:

| Parameter Index | SINC Physical Register | System V AMD64 (Standard C) |
| :---: | :---: | :---: |
| **Param 0** | `%rcx` | `%rdi` |
| **Param 1** | `%rdx` | `%rsi` |
| **Param 2** | `%rbx` | `%rdx` |
| **Param 3** | `%rsi` | `%rcx` |
| **Param 4** | `%rdi` | `%r8` |
| **Param 5** | `%r8` | `%r9` |
| **Param 6 – 9** | `%r9`, `%r13`, `%r14`, `%r15` | Stack |
| **Param 10 – 13** | `%rax`, `%r10`, `%r11`, `%r12` | Stack |
| **Return Value** | `%rax` | `%rax` |

Return values are passed in `%rax` in both SINC and standard C. Zero-argument SINC functions return values directly to standard C without register shuffling.

---

## 2. Calling SINC from C (Host Embedding & Compute DSL)

SINC functions can be compiled directly into a self-contained 64-byte header `.safe` v2 binary payload using `./bin/sinc <source.sinc> <output.safe>` (or `./bin/sinc.elf` for pre-encoded `.trg` inputs). Any C, C++, or Rust application can embed and execute SINC machine code in microseconds with **zero external toolchain dependencies** (no GCC, Clang, or LLVM required).

### The `.safe` v2 Binary Header Layout

A `.safe` v2 file (`v0.0.2+`, unified certificate layout in `v0.0.3`) begins with a **64-byte descriptor & capability header** (`8 × uint64_t`):

| Offset (Bytes) | Field | Type | Description |
| :---: | :---: | :---: | :--- |
| `0 .. 7` | Magic / Ver | `uint64_t` | SINC Safe Signature `0x53414645` (`"SAFE"`) in low 32 bits, Version `2` in high 32 bits (`1396786245 \| (2 << 32)`) *(Legacy v1 used `1 << 32`)* |
| `8 .. 15` | `code_len` | `uint64_t` | Total length of raw x86-64 machine code payload in bytes |
| `16 .. 23` | `main_offset` | `uint64_t` | Byte offset from code payload start to the `main` entrypoint |
| `24 .. 31` | `alignment` | `uint64_t` | Header size / hardware cache-line alignment (`64` bytes in `.safe` v2; `32` bytes in legacy v1) |
| `32 .. 39` | `cert_flags` | `uint64_t` | Packed static contract: `fn_eff` (`bits 0..7`), `has_raw` (`bit 8`), `write_mask` (`bits 16..23`), `param_cnt` (`bits 24..31`) |
| `40 .. 63` | `param_caps[0..4]` | `uint32_t[5]` | Per-parameter 32-bit contracts (2 per word in words `5..7`): `bits 0..27` = `:N` word capacity, `bit 28` = disjoint handle (`META_HANDLE`) |

The entrypoint address in memory is dynamically derived from `alignment` (`hdr[3]`, which equals `64` for `.safe` v2):
$$\text{Entry Address} = \text{mmap\_base} + \text{alignment} + \text{main\_offset}$$

### C Invocation Helpers

Because SINC takes parameters in `%rcx`, `%rdx`, `%rbx`, `%rsi`, `%rdi` (`SPINE_PARAM_REGS`), calling SINC from C requires moving C arguments into SINC's registers before the `call`:

```c
// Invocation macro: 1 argument
static inline int64_t call_sinc_1(void *func_ptr, int64_t arg0) {
    int64_t result;
    register int64_t r0 __asm__("rcx") = arg0;
    __asm__ volatile (
        "call *%2\n\t"
        : "=a"(result), "+r"(r0)
        : "m"(func_ptr)
        : "rdx", "rbx", "rsi", "rdi", "r8", "r9", "r10", "r11", "r13", "r14", "r15", "memory"
    );
    return result;
}

// Invocation macro: 3 arguments (e.g. buffer pointer, length, multiplier)
static inline int64_t call_sinc_3(void *func_ptr, int64_t a0, int64_t a1, int64_t a2) {
    int64_t result;
    register int64_t r0 __asm__("rcx") = a0;
    register int64_t r1 __asm__("rdx") = a1;
    register int64_t r2 __asm__("rbx") = a2;
    __asm__ volatile (
        "call *%4\n\t"
        : "=a"(result), "+r"(r0), "+r"(r1), "+r"(r2)
        : "m"(func_ptr)
        : "rsi", "rdi", "r8", "r9", "r10", "r11", "r13", "r14", "r15", "memory"
    );
    return result;
}
```

### Complete Working Example: Zero-Copy C $\to$ SINC Memory Processing

```c
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>

int main(void) {
    // 1. Open and mmap the compiled SINC .safe payload into RWX memory
    int fd = open("kernel.safe", O_RDONLY);
    size_t size = lseek(fd, 0, SEEK_END);
    lseek(fd, 0, SEEK_SET);

    void *mem = mmap(NULL, size, PROT_READ | PROT_WRITE | PROT_EXEC,
                     MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    read(fd, mem, size);
    close(fd);

    uint64_t *hdr = (uint64_t*)mem;
    void *sinc_fn = (void*)((char*)mem + hdr[3] + hdr[2]); // main entrypoint (hdr[3] == 64 in .safe v2)

    // 2. Allocate standard C array
    int64_t N = 1000000;
    int64_t *buffer = (int64_t*)malloc(N * sizeof(int64_t));
    for (int64_t i = 0; i < N; i++) buffer[i] = i;

    // 3. Invoke SINC to transform C memory in-place (buffer, N, multiplier=7)
    int64_t res = call_sinc_3(sinc_fn, (int64_t)buffer, N, 7);

    // 4. Verify in C
    printf("Processed %ld elements. buffer[10] = %ld (Expected: 71)\n", res, buffer[10]);

    free(buffer);
    munmap(mem, size);
    return 0;
}
```

---

## 3. Calling C from SINC (`extern fn` & Reverse Thunk Table)

SINC can declare foreign functions using the `extern fn` syntax:

```sinc
extern fn c_print_num!();
extern fn c_compute!();

fn main!() [
    c_print_num!(42);
    val = c_compute!(10, 20);
    ret val;
]
```

### The Reverse 32-Byte Stride Thunk Table

In self-hosted `.safe` emission, SINC does not produce unresolved linker symbols. Instead, it emits `call` instructions targeting **negative offsets relative to the code start**:

$$\text{Call Target} = \text{code\_start} - (32 \times \text{extern\_index})$$

* **1st `extern fn`**: calls `code_start - 32`
* **2nd `extern fn`**: calls `code_start - 64`
* **$k$-th `extern fn`**: calls `code_start - (k \times 32)`

Immediately preceding the code payload, the host reserves headroom (e.g. 256 bytes) and writes a 16-byte to 32-byte translation thunk in each slot. *(Read `hdr[2]` / `hdr[3]` before writing thunks if the `.safe` 64-byte header sits directly before `code_start`, since slot `-64` overlaps bytes `0..18` of the header.)*

### Writing Bridge Thunks in C

Each 32-byte slot receives a tiny assembly bridge that translates SINC registers to System V registers and jumps to the C callback:

```c
// Bridge Thunk for 1-argument C function: void c_callback(int64_t arg0)
void install_thunk_1arg(char *slot, void *target_c_func) {
    int idx = 0;
    slot[idx++] = 0x48; slot[idx++] = 0x89; slot[idx++] = 0xcf; // movq %rcx, %rdi (SINC Arg 0 -> C Arg 0)
    slot[idx++] = 0x49; slot[idx++] = 0xbb;                     // movabs $target, %r11
    uint64_t addr = (uint64_t)target_c_func;
    for (int i = 0; i < 8; i++) {
        slot[idx++] = (char)((addr >> (i * 8)) & 0xff);
    }
    slot[idx++] = 0x41; slot[idx++] = 0xff; slot[idx++] = 0xe3; // jmp *%r11
}

// Bridge Thunk for 2-argument C function: int64_t c_callback(int64_t a, int64_t b)
void install_thunk_2arg(char *slot, void *target_c_func) {
    int idx = 0;
    slot[idx++] = 0x48; slot[idx++] = 0x89; slot[idx++] = 0xcf; // movq %rcx, %rdi (SINC Arg 0 -> C Arg 0)
    slot[idx++] = 0x48; slot[idx++] = 0x89; slot[idx++] = 0xd6; // movq %rdx, %rsi (SINC Arg 1 -> C Arg 1)
    slot[idx++] = 0x49; slot[idx++] = 0xbb;                     // movabs $target, %r11
    uint64_t addr = (uint64_t)target_c_func;
    for (int i = 0; i < 8; i++) {
        slot[idx++] = (char)((addr >> (i * 8)) & 0xff);
    }
    slot[idx++] = 0x41; slot[idx++] = 0xff; slot[idx++] = 0xe3; // jmp *%r11
}
```

When SINC calls `c_compute!(10, 20)`, execution jumps to `code_start - 64`, which moves `%rcx` to `%rdi`, `%rdx` to `%rsi`, jumps to the C function, receives the return value in `%rax`, and returns directly to SINC!

---

## 4. Standard Linux Syscall Thunks (`elf_packager`)

When packaging a `.safe` binary into a standalone ELF executable via `packager_bin`, the packager automatically writes the default 288-byte thunk table at `0x4000a0`:

| Thunk Offset | Syscall / Function | Machine Code Implementation |
| :---: | :--- | :--- |
| **Offset 0** | `sys_ioctl!(fd, req, arg)` | `mov %rcx, %rdi; mov %rdx, %rsi; mov %rbx, %rdx; mov $16, %eax; syscall; ret` |
| **Offset 32** | `get_argv!()` | `mov %r12, %rax; ret` |
| **Offset 64** | `sys_getdents64!(fd, dirp, count)` | `mov %rcx, %rdi; mov %rdx, %rsi; mov %rbx, %rdx; mov $217, %eax; syscall; ret` |
| **Offset 96** | `sys_exit!(code)` | `mov %rcx, %rdi; mov $60, %eax; syscall` |
| **Offset 128** | `sys_close!(fd)` | `mov %rcx, %rdi; mov $3, %eax; syscall` |
| **Offset 160** | `sys_write!(fd, buf, len)` | `mov %rcx, %rdi; mov %rdx, %rsi; mov %rbx, %rdx; mov $1, %eax; syscall; ret` |
| **Offset 192** | `sys_read!(fd, buf, len)` | `mov %rcx, %rdi; mov %rdx, %rsi; mov %rbx, %rdx; mov $0, %eax; syscall; ret` |
| **Offset 224** | `sys_open!(path, flags, mode)` | `mov %rcx, %rdi; mov %rdx, %rsi; mov $420, %edx; mov $2, %eax; syscall; ret` |
| **Offset 256** | `sys_mmap!(size)` | `mmap(0x20000000, size, PROT_READ\|WRITE, MAP_ANON\|PRIVATE, -1, 0)` |

### Inspecting Minimal Program-Header-Only ELFs

`packager_bin` produces minimal, sovereign Linux executables with `e_shnum = 0` (zero section headers). Because there is no `.text` section header table, ordinary section-based `objdump -d app.elf` reports no machine code sections.

To disassemble the executable with standard GNU binutils, disassemble the binary image directly from its entrypoint:

```bash
objdump -D -b binary -m i386:x86-64 \
  --adjust-vma=0x400000 \
  --start-address=0x400078 app.elf
```

---

## 5. Native Linux Terminal Engine (`os_linux.sinc`)

`steel/sys/os_linux.sinc` provides standalone, zero-dependency raw terminal control directly over Linux `ioctl`:

| Function | Mode | Description |
| :--- | :--- | :--- |
| `steel_tty_raw!(raw@, saved@)` | Single-Char Raw | Clears `ICANON`, `ECHO`, `ISIG`, sets `VMIN=1, VTIME=0`. Reads deliver single characters immediately without Enter. |
| `steel_tty_nonblocking!(raw@, saved@)` | Non-Blocking Polled | Sets `VMIN=0, VTIME=0`. `sys_read!(0, buf, 1)` returns 0 immediately if no key was pressed. Zero CPU spinning. |
| `steel_tty_cooked!(saved@)` | Canonical Cooked | Restores terminal attributes to original state before program exit. |
| `steel_tty_winsize!(win@)` | Dimensions Query | Queries rows (`win@[0] & 65535`) and columns (`(win@[0] >> 16) & 65535`). |

---

## 6. Static C/C++ Linking via `packager_o` (ELF Relocatable Objects)

While `.safe` files can be dynamically mapped at runtime or packaged into standalone executables via `packager_bin`, SINC also provides **`packager_o`** (`steel/sys/obj_packager.sinc`) to produce standard 64-bit ELF relocatable object files (`ET_REL` / `.o`).

This allows SINC modules to be **directly linked with C and C++ projects using standard toolchains (GCC, Clang, or GNU ld)** without dynamic loading or external assemblers.

### Tool Workflow

```bash
# 1. Compile SINC to .safe
./bin/sinc.elf math_kernel.sinc math_kernel.safe

# 2. Package .safe to .o with an exported global symbol
./bin/packager_o math_kernel.safe math_kernel.o sinc_math_kernel

# 3. Link directly with GCC or Clang
gcc -O3 main.c math_kernel.o -o my_app
```

### Relocatable Object File Structure (`ET_REL`)

`packager_o` constructs a standards-compliant 64-bit ELF object file with 5 sections:

| Section Index | Section Name | Type | Description |
| :---: | :--- | :--- | :--- |
| `0` | `SHN_UNDEF` | `NULL` | Required ELF null section |
| `1` | `.text` | `PROGBITS` (`AX`) | Raw x86-64 machine code payload from `.safe` (16-byte aligned) |
| `2` | `.strtab` | `STRTAB` | Symbol string table containing the exported function name |
| `3` | `.symtab` | `SYMTAB` | Symbol table exporting `sinc_math_kernel` as `STB_GLOBAL \| STT_FUNC` |
| `4` | `.shstrtab` | `STRTAB` | Section header string table |

### Complete Working C Integration Example

```c
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <assert.h>

// 1. Declare the SINC function exported in .symtab
extern void sinc_transform(void);

// 2. 3-instruction hardware bridge for SINC's SPINE ABI
static inline int64_t call_sinc_transform(void *fn, int64_t *buf, int64_t len, int64_t factor) {
    int64_t res;
    register int64_t r0 __asm__("rcx") = (int64_t)buf;
    register int64_t r1 __asm__("rdx") = len;
    register int64_t r2 __asm__("rbx") = factor;
    __asm__ volatile (
        "call *%4\n\t"
        : "=a"(res), "+r"(r0), "+r"(r1), "+r"(r2)
        : "m"(fn)
        : "rsi", "rdi", "r8", "r9", "r10", "r11", "r13", "r14", "r15", "memory"
    );
    return res;
}

int main(void) {
    int64_t N = 1000000;
    int64_t *data = (int64_t*)malloc(N * sizeof(int64_t));
    for (int64_t i = 0; i < N; i++) data[i] = i;

    // Mutate C array in-place via SINC AVX-512 kernel (zero-copy)
    call_sinc_transform(sinc_transform, data, N, 5);

    assert(data[10] == 50);
    printf("Successfully transformed %ld elements via linked SINC .o kernel!\n", N);

    free(data);
    return 0;
}
```

---

## 7. Summary of FFI Capabilities

| Capability | Status | Implementation Details |
| :--- | :---: | :--- |
| **Static C/C++ Linking (`.o`)** | Supported | Emits ELF `ET_REL` via `packager_o` (linkable via `gcc`/`clang`/`ld`) |
| **Direct Zero-Arg Invocation** | Supported | Identical `%rax` return ABI across SINC and standard C |
| **C $\to$ SINC Invocation** | Supported | **9.35 nanoseconds / call** via 3-instruction SPINE bridge |
| **SINC $\to$ C Callbacks** | Supported | **12.1 nanoseconds / call** via reverse 32-byte thunk |
| **Zero-Copy Memory Sharing** | Supported | **28.15 GB/s** (memory bus saturation, direct pointer passing) |
| **Multi-Object Composition** | Supported | Link multiple independent SINC `.o` modules with C simultaneously |

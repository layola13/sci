# Hosted x86-64 asm programs (Linux)

Use this explicit driver when an application uses native services such as
files, networking, timers or formatting. It does not compile the application
through LLVM. A system C compiler and the development files for the platform
libraries used by the native SA runtime (including ICU on Linux) are required.

    zig build sa-std-static asm-std-archive
    sa build-asm path/to/app.sa --asm-driver=hosted -o app

Compile additional hand-linked SA modules with `--lib --asm-hosted-module`:
freestanding and hosted modules use different allocation ABIs and must not be
mixed. The standard-library preparation step builds the right pair automatically.
The C runtime supplies process startup. A single native SA runtime supplies
host services and owns their handles. The SA std modules are assembled with
the SA compiler into a separate archive, containing no freestanding substitute
host implementations. Do not substitute libsa_std_asm.a for that archive or
mix handles between runtime implementations.

The driver accepts CC to select the system compiler. It resolves libsa_std.a
like a native build. It finds libsa_std_asm_modules.a next to that archive or
in the source build location; SA_ASM_MODULES_ARCHIVE can specify an explicit
path for staged installations. Missing archives or link failures are errors.
The system, zigcc and lld drivers retain their existing freestanding behavior.

Smoke check for a single environment handle provider:

    sa build-asm tests/asm_hosted_handle_smoke.sa --asm-driver=hosted -o hosted-test
    SA_ASM_HOSTED_TEST=works ./hosted-test

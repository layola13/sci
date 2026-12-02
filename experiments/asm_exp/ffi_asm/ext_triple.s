# Hand-written SysV AMD64 routine called from SA via @extern sa_ext_triple.
# Contract: rdi = i64 argument, rax = i64 result; callee-saved regs untouched.
    .text
    .global sa_ext_triple
    .type sa_ext_triple, @function
sa_ext_triple:
    imulq $3, %rdi
    movq %rdi, %rax
    ret
    .size sa_ext_triple, .-sa_ext_triple
    .section .note.GNU-stack,"",@progbits

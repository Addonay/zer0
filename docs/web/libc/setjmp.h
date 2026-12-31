/* WebAssembly has no setjmp. FreeType only jumps out of a broken font or a
 * full glyph buffer: the web build ships its own fonts and a larger buffer
 * (zer0_ftoption.h), so a jump is a bug and stops the program. */
#ifndef ZER0_WEB_SETJMP_H
#define ZER0_WEB_SETJMP_H
typedef int jmp_buf[1];
#define setjmp(env) ((void)(env), 0)
#define longjmp(env, value) __builtin_trap()
#endif

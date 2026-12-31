/* cozmic's FreeType options, with room for a large glyph in one go: see
 * setjmp.h. */
#include <cozmic_ftoption.h>
#undef FT_RENDER_POOL_SIZE
#define FT_RENDER_POOL_SIZE 262144L

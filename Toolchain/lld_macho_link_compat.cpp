// LLVM 18 dropped the leading `canExitEarly` parameter from lld's reusable
// Mach-O entry point, but the compiler engine resolves it by the LLVM 14
// mangled name (`lld::macho::link(ArrayRef<const char*>, bool, raw_ostream&,
// raw_ostream&)`). Export a forwarding overload with the old shape so the app
// keeps working against both toolchain generations.
#include "llvm/ADT/ArrayRef.h"
#include "llvm/Support/raw_ostream.h"

namespace lld {
namespace macho {

bool link(llvm::ArrayRef<const char *> args, llvm::raw_ostream &stdoutOS,
          llvm::raw_ostream &stderrOS, bool exitEarly, bool disableOutput);

bool link(llvm::ArrayRef<const char *> args, bool canExitEarly,
          llvm::raw_ostream &stdoutOS, llvm::raw_ostream &stderrOS) {
  (void)canExitEarly;
  return link(args, stdoutOS, stderrOS, /*exitEarly=*/false,
              /*disableOutput=*/false);
}

} // namespace macho
} // namespace lld

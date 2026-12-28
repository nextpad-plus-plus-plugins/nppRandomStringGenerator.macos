// nppRandomStringGenerator.macos — generation engine.
// Pure C++ port of Modules/StringGenerator.cs + the charset assembly from
// Forms/ConfigAndGenerate.cs, testable without AppKit.
//
// Deliberate divergences from the Windows plugin (documented in README):
//  - Random characters come from a CSPRNG (arc4random) instead of
//    System.Random seeded once from crypto bytes.
//  - Values are emitted in deterministic order across worker threads
//    (upstream interleaved whole blocks nondeterministically).
//  - Inline/Replace rejoin lines with the document's own EOL instead of
//    normalizing everything to the platform newline.
//  - The character-constraint loops cap their retries so a degenerate
//    charset (e.g. a single character with "no duplicates") cannot hang.
// Kept for parity: random length is min..max-1 (C# Random.Next upper bound
// is exclusive), and Replace substitutes every occurrence in a line with
// that line's single generated value.

#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace rsg {

// Bound-exclusive random source. The default uses arc4random_uniform;
// tests install a seeded deterministic one.
using RandomFn = std::function<uint32_t(uint32_t bound)>;
RandomFn defaultRandom();
RandomFn seededRandom(uint64_t seed);  // mt19937_64, for tests

// ── charset assembly (ConfigAndGenerate.ButtonGenerate_Click) ───────────────

struct CharsetOptions {
    bool numbers = true;
    bool lowercase = true;
    bool uppercase = true;
    bool symbols = true;
    std::string symbolSet;        // TextboxSymbols
    bool noSimilar = true;        // strips i I 1 l L o O 0 | ! j J
    bool beginWithLetter = true;  // builds the start-character pool
    bool inlineMode = false;      // strips the separator text from the pools
    std::string separator;
};

struct Charset {
    std::string available;  // AvailableCharacters
    std::string start;      // StartCharacters
};
Charset buildCharset(const CharsetOptions &o);

// ── generation (StringGenerator) ────────────────────────────────────────────

enum class OutputMode { NewDocument, CurrentDocument, Inline, Replace };

struct GenerateOptions {
    Charset charset;
    bool useStartCharacters = false;
    bool noSequential = false;      // IsSequential: reject code-point ±1 runs
    bool noDuplicate = false;       // IsDuplicate: reject equal neighbours
    int stringLength = 32;
    bool randomLength = false;      // DoRandom
    int randomMin = 16;
    int randomMax = 64;             // exclusive, as upstream (C# rnd.Next)
    std::string prefix;
    std::string suffix;
    int quantity = 8;

    bool guids = false;             // the GUID's tab
    std::string guidFormat = "D";   // N D B P X
    int guidQuantity = 8;

    OutputMode mode = OutputMode::NewDocument;
    std::string separator = ";";    // Inline: appended before each value
    std::string replaceToken;       // Replace: placeholder per line

    int cores = 2;
    RandomFn random;                // empty → defaultRandom(); single-thread use
    // Per-worker source for multi-core runs (a single RandomFn must not be
    // shared across threads — mt19937 is not thread-safe). Empty → each
    // worker uses defaultRandom(), which is thread-safe.
    std::function<RandomFn(int workerIndex)> randomFactory;
};

struct GenerateResult {
    // NewDocument/CurrentDocument: `text` is the block to append (one value
    // per line, trailing newline included, '\n' separators — the caller maps
    // to the document's EOL when inserting).
    // Inline/Replace: `lines` is the transformed copy of the input lines.
    std::string text;
    std::vector<std::string> lines;
    bool cancelled = false;
    double seconds = 0;
};

// One random value (no prefix/suffix), exposed for tests.
std::string randomValue(const GenerateOptions &o, const RandomFn &rnd);

// GUID helpers. Formats as .NET Guid.ToString: N D B P X (lowercase).
// "UE" produces "(ID=<32 hex>)" — used by the Insert GUID dialog.
std::string randomGuid(const std::string &format, const RandomFn &rnd);

// Runs the whole job across `cores` worker threads. For Inline/Replace pass
// the document's lines in `inputLines`. `cancel` may be flipped from another
// thread. Pure computation: no Scintilla access.
GenerateResult generate(const GenerateOptions &o,
                        const std::vector<std::string> &inputLines,
                        std::atomic<bool> &cancel);

// Splits document text on \r\n, \n and \r (StringSplitOptions.None parity:
// a trailing newline yields a final empty element).
std::vector<std::string> splitLines(const std::string &text);

}  // namespace rsg

// nppRandomStringGenerator.macos — engine unit tests.
// Build: cmake --build build-rel --target rsg_test && ./build-rel/rsg_test

#include "RsgGenerator.h"
#include "RsgSettings.h"

#include <unistd.h>

#include <cctype>
#include <cstdio>
#include <cstring>
#include <set>

using namespace rsg;

static int g_pass = 0, g_fail = 0;
#define CHECK(cond, what)                               \
    do {                                                \
        if (cond) { g_pass++; }                         \
        else { g_fail++; printf("[FAIL] %s\n", what); } \
    } while (0)

static bool allIn(const std::string &value, const std::string &set) {
    for (char c : value)
        if (set.find(c) == std::string::npos) return false;
    return true;
}

int main() {
    std::atomic<bool> noCancel{false};

    // ── charset assembly (ConfigAndGenerate parity) ──────────────────────────
    {
        CharsetOptions o;
        o.symbolSet = "!@#$%";
        Charset cs = buildCharset(o);
        CHECK(cs.available.find('a') != std::string::npos &&
              cs.available.find('Z') != std::string::npos &&
              cs.available.find('5') != std::string::npos &&
              cs.available.find('#') != std::string::npos,
              "all classes contribute");
        // noSimilar strips i I 1 l L o O 0 | ! j J
        CHECK(cs.available.find('i') == std::string::npos &&
              cs.available.find('O') == std::string::npos &&
              cs.available.find('1') == std::string::npos &&
              cs.available.find('0') == std::string::npos &&
              cs.available.find('!') == std::string::npos &&
              cs.available.find('j') == std::string::npos,
              "similar characters stripped");
        CHECK(!cs.start.empty() && allIn(cs.start, cs.available),
              "start pool is letters within the available pool");
        for (char c : cs.start)
            if (isdigit((unsigned char)c) || !isalpha((unsigned char)c))
                { CHECK(false, "start pool letters only"); break; }

        CharsetOptions inl = o;
        inl.inlineMode = true;
        inl.separator = "9";
        Charset cs2 = buildCharset(inl);
        CHECK(cs2.available.find('9') == std::string::npos,
              "inline separator removed from pool");

        CharsetOptions none;
        none.numbers = none.lowercase = none.uppercase = none.symbols = false;
        CHECK(buildCharset(none).available.empty(), "empty selection yields empty pool");
    }

    // ── value generation ─────────────────────────────────────────────────────
    {
        GenerateOptions o;
        o.charset = buildCharset(CharsetOptions{});
        o.stringLength = 24;
        RandomFn rnd = seededRandom(42);
        std::string v = randomValue(o, rnd);
        CHECK(v.size() == 24, "fixed length honored");
        CHECK(allIn(v, o.charset.available + o.charset.start),
              "value drawn from pool");

        // begin-with-letter
        o.useStartCharacters = true;
        bool alwaysLetter = true;
        for (int i = 0; i < 50; i++) {
            std::string s = randomValue(o, rnd);
            if (!isalpha((unsigned char)s[0])) alwaysLetter = false;
        }
        CHECK(alwaysLetter, "begin-with-letter respected");

        // random length: C# parity — upper bound EXCLUSIVE
        o.randomLength = true;
        o.randomMin = 5;
        o.randomMax = 8;
        bool sawMin = false, sawMaxMinus1 = false, inBounds = true, sawMax = false;
        for (int i = 0; i < 300; i++) {
            size_t n = randomValue(o, rnd).size();
            if (n == 5) sawMin = true;
            if (n == 7) sawMaxMinus1 = true;
            if (n == 8) sawMax = true;
            if (n < 5 || n > 7) inBounds = false;
        }
        CHECK(inBounds && sawMin && sawMaxMinus1 && !sawMax,
              "random length in [min, max-1] (upstream exclusive bound)");
        o.randomLength = false;

        // no duplicate neighbours
        o.noDuplicate = true;
        bool noDup = true;
        for (int i = 0; i < 50; i++) {
            std::string s = randomValue(o, rnd);
            for (size_t k = 1; k < s.size(); k++)
                if (s[k] == s[k - 1]) noDup = false;
        }
        CHECK(noDup, "no duplicate consecutive characters");

        // no sequential neighbours (code point ±1)
        o.noDuplicate = false;
        o.noSequential = true;
        bool noSeq = true;
        for (int i = 0; i < 50; i++) {
            std::string s = randomValue(o, rnd);
            for (size_t k = 1; k < s.size(); k++)
                if (s[k] == s[k - 1] + 1 || s[k] == s[k - 1] - 1) noSeq = false;
        }
        CHECK(noSeq, "no sequential characters");

        // degenerate charset cannot hang (divergence: retry cap)
        GenerateOptions tiny;
        tiny.charset.available = "a";
        tiny.noDuplicate = true;
        tiny.stringLength = 5;
        std::string t = randomValue(tiny, rnd);
        CHECK(t == "aaaaa", "retry cap prevents the upstream infinite loop");
    }

    // ── GUID formats ─────────────────────────────────────────────────────────
    {
        RandomFn rnd = seededRandom(7);
        std::string n = randomGuid("N", rnd);
        CHECK(n.size() == 32 && allIn(n, "0123456789abcdef"), "N: 32 hex");
        std::string d = randomGuid("D", rnd);
        CHECK(d.size() == 36 && d[8] == '-' && d[13] == '-' && d[18] == '-' &&
              d[23] == '-', "D: hyphenated");
        CHECK(d[14] == '4', "version 4");
        CHECK(d[19] == '8' || d[19] == '9' || d[19] == 'a' || d[19] == 'b',
              "RFC 4122 variant");
        std::string b = randomGuid("B", rnd);
        CHECK(b.front() == '{' && b.back() == '}' && b.size() == 38, "B: braces");
        std::string p = randomGuid("P", rnd);
        CHECK(p.front() == '(' && p.back() == ')' && p.size() == 38, "P: parens");
        std::string x = randomGuid("X", rnd);
        CHECK(x.rfind("{0x", 0) == 0 && x.find(",{0x") != std::string::npos &&
              x.back() == '}', "X: struct form");
        std::string ue = randomGuid("UE", rnd);
        CHECK(ue.rfind("(ID=", 0) == 0 && ue.back() == ')' && ue.size() == 37,
              "UE: (ID=<32 hex>)");
    }

    // ── splitLines parity ────────────────────────────────────────────────────
    {
        auto l = splitLines("a\r\nb\nc\rd");
        CHECK(l.size() == 4 && l[0] == "a" && l[1] == "b" && l[2] == "c" &&
              l[3] == "d", "mixed EOLs split");
        auto t = splitLines("x\n");
        CHECK(t.size() == 2 && t[1] == "", "trailing newline yields empty tail");
    }

    // ── bulk generate: new-document block ────────────────────────────────────
    {
        GenerateOptions o;
        o.charset = buildCharset(CharsetOptions{});
        o.stringLength = 10;
        o.quantity = 1000;
        o.cores = 4;
        o.prefix = "P_";
        o.suffix = "_S";
        o.randomFactory = [](int i) { return seededRandom(100 + (uint64_t)i); };
        std::atomic<bool> cancel{false};
        GenerateResult r = generate(o, {}, cancel);
        CHECK(!r.cancelled, "bulk run completes");
        int linesOut = 0;
        size_t pos = 0;
        while ((pos = r.text.find('\n', pos)) != std::string::npos) { linesOut++; pos++; }
        CHECK(linesOut == 1000, "exactly quantity values emitted across threads");
        CHECK(r.text.rfind("P_", 0) == 0, "prefix applied");
        CHECK(r.text.find("_S\n") != std::string::npos, "suffix applied");
    }

    // ── inline mode ──────────────────────────────────────────────────────────
    {
        GenerateOptions o;
        o.charset = buildCharset(CharsetOptions{});
        o.stringLength = 6;
        o.mode = OutputMode::Inline;
        o.separator = ";";
        o.cores = 3;
        o.randomFactory = [](int i) { return seededRandom(200 + (uint64_t)i); };
        std::vector<std::string> lines = {"one", "two", "three", "four", "five"};
        std::atomic<bool> cancel{false};
        GenerateResult r = generate(o, lines, cancel);
        CHECK(r.lines.size() == 5, "inline keeps line count");
        bool ok = true;
        for (size_t i = 0; i < r.lines.size(); i++) {
            if (r.lines[i].rfind(lines[i] + ";", 0) != 0) ok = false;
            if (r.lines[i].size() != lines[i].size() + 1 + 6) ok = false;
        }
        CHECK(ok, "each line gains ';' + 6-char value");
    }

    // ── replace mode ─────────────────────────────────────────────────────────
    {
        GenerateOptions o;
        o.charset = buildCharset(CharsetOptions{});
        o.stringLength = 4;
        o.mode = OutputMode::Replace;
        o.replaceToken = "{{R}}";
        o.cores = 2;
        o.randomFactory = [](int i) { return seededRandom(300 + (uint64_t)i); };
        std::vector<std::string> lines = {"a {{R}} b {{R}}", "no token", "{{R}}"};
        std::atomic<bool> cancel{false};
        GenerateResult r = generate(o, lines, cancel);
        CHECK(r.lines[0].find("{{R}}") == std::string::npos,
              "all occurrences in a line replaced");
        // both occurrences in line 0 share ONE value (upstream parity)
        std::string l0 = r.lines[0];
        std::string v = l0.substr(2, 4);
        CHECK(l0 == "a " + v + " b " + v, "same value for every occurrence in a line");
        CHECK(r.lines[1] == "no token", "token-free lines untouched");
        CHECK(r.lines[2].size() == 4, "whole-line token replaced");
    }

    // ── GUID bulk + cancel ───────────────────────────────────────────────────
    {
        GenerateOptions o;
        o.guids = true;
        o.guidFormat = "B";
        o.guidQuantity = 50;
        o.cores = 2;
        o.randomFactory = [](int i) { return seededRandom(400 + (uint64_t)i); };
        std::atomic<bool> cancel{false};
        GenerateResult r = generate(o, {}, cancel);
        int count = 0;
        size_t pos = 0;
        while ((pos = r.text.find("{", pos)) != std::string::npos) { count++; pos++; }
        CHECK(count == 50, "50 braced GUIDs");

        std::atomic<bool> pre{true};  // cancelled before start
        GenerateResult rc = generate(o, {}, pre);
        CHECK(rc.cancelled, "pre-cancelled run reports cancelled");
    }

    // ── settings round trip ──────────────────────────────────────────────────
    {
        char tmpl[] = "/tmp/rsg_test_XXXXXX";
        std::string dir = mkdtemp(tmpl);
        std::string path = dir + "/sub/nppRandomStringGenerator.ini";
        Settings s;
        s.load(path);  // creates with defaults
        CHECK(s.getInt("NumericUpDownLength") == 32, "default length 32");
        CHECK(s.getBool("CheckboxSimilar"), "default similar true");
        CHECK(s.get("TextboxReplace") == "{{REPLACE}}", "default placeholder");
        s.setInt("NumericUpDownLength", 48);
        s.set("QuickGuidFormat", "radioUE");
        s.save();
        Settings s2;
        s2.load(path);
        CHECK(s2.getInt("NumericUpDownLength") == 48 &&
              s2.get("QuickGuidFormat") == "radioUE", "values persist");
        Settings s3;
        s3.load(path, /*reset=*/true);
        CHECK(s3.getInt("NumericUpDownLength") == 32, "reset restores defaults");
    }

    printf("RESULT: %s (%d pass, %d fail)\n", g_fail ? "FAILURES" : "ALL PASS",
           g_pass, g_fail);
    return g_fail ? 1 : 0;
}

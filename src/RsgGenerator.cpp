// nppRandomStringGenerator.macos — generation engine implementation.

#include "RsgGenerator.h"

#include <stdlib.h>  // arc4random_uniform

#include <chrono>
#include <cstdio>
#include <random>
#include <thread>

namespace rsg {

RandomFn defaultRandom() {
    return [](uint32_t bound) -> uint32_t {
        return bound ? arc4random_uniform(bound) : 0;
    };
}

RandomFn seededRandom(uint64_t seed) {
    auto eng = std::make_shared<std::mt19937_64>(seed);
    return [eng](uint32_t bound) -> uint32_t {
        return bound ? (uint32_t)((*eng)() % bound) : 0;
    };
}

// ── charset assembly ────────────────────────────────────────────────────────

static void eraseChars(std::string &s, const std::string &bad) {
    std::string out;
    out.reserve(s.size());
    for (char c : s)
        if (bad.find(c) == std::string::npos) out.push_back(c);
    s = out;
}

static void eraseSubstring(std::string &s, const std::string &sub) {
    if (sub.empty()) return;
    size_t pos;
    while ((pos = s.find(sub)) != std::string::npos) s.erase(pos, sub.size());
}

Charset buildCharset(const CharsetOptions &o) {
    Charset cs;
    if (o.numbers) cs.available += "0123456789";
    if (o.lowercase) {
        cs.available += "abcdefghijklmnopqrstuvwxyz";
        if (o.beginWithLetter) cs.start += "abcdefghijklmnopqrstuvwxyz";
    }
    if (o.uppercase) {
        cs.available += "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        if (o.beginWithLetter) cs.start += "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    }
    if (o.symbols && !o.symbolSet.empty()) cs.available += o.symbolSet;
    if (o.noSimilar) {
        // Regex [iI1lLoO0|!jJ] with IgnoreCase in the original.
        static const std::string kSimilar = "iI1lLoO0|!jJ";
        eraseChars(cs.available, kSimilar);
        if (o.beginWithLetter) eraseChars(cs.start, kSimilar);
    }
    if (o.inlineMode && !o.separator.empty()) {
        // Upstream used String.Replace, i.e. substring removal.
        eraseSubstring(cs.available, o.separator);
        if (o.beginWithLetter) eraseSubstring(cs.start, o.separator);
    }
    return cs;
}

// ── value generation ────────────────────────────────────────────────────────

static const int kConstraintRetryCap = 100;  // divergence: upstream could hang

std::string randomValue(const GenerateOptions &o, const RandomFn &rnd) {
    const std::string &avail = o.charset.available;
    const std::string &start = o.charset.start;
    if (avail.empty()) return "";

    int length = o.stringLength;
    if (o.randomLength && o.randomMax > o.randomMin)
        length = o.randomMin + (int)rnd((uint32_t)(o.randomMax - o.randomMin));

    std::string out;
    out.reserve((size_t)length);
    int previous = 0;
    for (int y = 0; y < length; y++) {
        if (y == 0 && o.useStartCharacters && !start.empty()) {
            char c = start[rnd((uint32_t)start.size())];
            out.push_back(c);
            previous = (unsigned char)c;
            continue;
        }
        int current = (unsigned char)avail[rnd((uint32_t)avail.size())];
        if (o.noSequential) {
            int tries = 0;
            while ((previous - 1 == current || previous + 1 == current) &&
                   ++tries < kConstraintRetryCap)
                current = (unsigned char)avail[rnd((uint32_t)avail.size())];
        }
        if (o.noDuplicate) {
            int tries = 0;
            while (previous == current && ++tries < kConstraintRetryCap)
                current = (unsigned char)avail[rnd((uint32_t)avail.size())];
        }
        previous = current;
        out.push_back((char)current);
    }
    return out;
}

std::string randomGuid(const std::string &format, const RandomFn &rnd) {
    // RFC 4122 v4, lowercase hex — Guid.NewGuid().ToString(format) parity.
    uint8_t b[16];
    for (int i = 0; i < 16; i++) b[i] = (uint8_t)rnd(256);
    b[6] = (uint8_t)((b[6] & 0x0F) | 0x40);
    b[8] = (uint8_t)((b[8] & 0x3F) | 0x80);

    char hex[33];
    // .NET renders the first three groups little-endian from its internal
    // ints, but for RANDOM bytes the layout is unobservable — plain
    // big-endian hex keeps every format self-consistent.
    for (int i = 0; i < 16; i++) snprintf(hex + i * 2, 3, "%02x", b[i]);

    std::string n(hex, 32);
    std::string d = n.substr(0, 8) + "-" + n.substr(8, 4) + "-" +
                    n.substr(12, 4) + "-" + n.substr(16, 4) + "-" + n.substr(20);
    if (format == "N") return n;
    if (format == "D" || format.empty()) return d;
    if (format == "B") return "{" + d + "}";
    if (format == "P") return "(" + d + ")";
    if (format == "UE") return "(ID=" + n + ")";
    if (format == "X") {
        char buf[128];
        snprintf(buf, sizeof(buf),
                 "{0x%s,0x%s,0x%s,{0x%s,0x%s,0x%s,0x%s,0x%s,0x%s,0x%s,0x%s}}",
                 n.substr(0, 8).c_str(), n.substr(8, 4).c_str(),
                 n.substr(12, 4).c_str(), n.substr(16, 2).c_str(),
                 n.substr(18, 2).c_str(), n.substr(20, 2).c_str(),
                 n.substr(22, 2).c_str(), n.substr(24, 2).c_str(),
                 n.substr(26, 2).c_str(), n.substr(28, 2).c_str(),
                 n.substr(30, 2).c_str());
        return buf;
    }
    return d;
}

std::vector<std::string> splitLines(const std::string &text) {
    std::vector<std::string> lines;
    std::string cur;
    for (size_t i = 0; i < text.size(); i++) {
        char c = text[i];
        if (c == '\r') {
            if (i + 1 < text.size() && text[i + 1] == '\n') i++;
            lines.push_back(cur);
            cur.clear();
        } else if (c == '\n') {
            lines.push_back(cur);
            cur.clear();
        } else {
            cur.push_back(c);
        }
    }
    lines.push_back(cur);  // StringSplitOptions.None parity
    return lines;
}

static void replaceAll(std::string &s, const std::string &from,
                       const std::string &to) {
    if (from.empty()) return;
    size_t pos = 0;
    while ((pos = s.find(from, pos)) != std::string::npos) {
        s.replace(pos, from.size(), to);
        pos += to.size();
    }
}

GenerateResult generate(const GenerateOptions &o,
                        const std::vector<std::string> &inputLines,
                        std::atomic<bool> &cancel) {
    GenerateResult result;
    auto t0 = std::chrono::steady_clock::now();

    bool perLine = o.mode == OutputMode::Inline || o.mode == OutputMode::Replace;
    int total = o.guids ? o.guidQuantity : o.quantity;
    if (perLine) total = (int)inputLines.size();
    if (total < 0) total = 0;

    int cores = o.cores < 1 ? 1 : o.cores;
    if (cores > total && total > 0) cores = total;
    if (cores < 1) cores = 1;

    std::vector<std::string> blocks((size_t)cores);
    std::vector<std::string> lines = inputLines;  // transformed in place
    std::vector<std::thread> threads;

    int workload = total / cores, extra = total % cores;
    for (int i = 0; i < cores; i++) {
        int begin = i * workload + (i < extra ? i : extra);
        int count = workload + (i < extra ? 1 : 0);
        threads.emplace_back([&, i, begin, count] {
            RandomFn rnd = o.randomFactory
                               ? o.randomFactory(i)
                               : (cores == 1 && o.random ? o.random
                                                         : defaultRandom());
            std::string block;
            for (int w = 0; w < count; w++) {
                if (cancel.load(std::memory_order_relaxed)) return;
                int index = begin + w;

                std::string value;
                if (o.guids) {
                    value = randomGuid(o.guidFormat, rnd);
                } else {
                    value = o.prefix + randomValue(o, rnd) + o.suffix;
                }

                switch (o.mode) {
                    case OutputMode::Inline:
                        lines[(size_t)index] += o.separator + value;
                        break;
                    case OutputMode::Replace:
                        replaceAll(lines[(size_t)index], o.replaceToken, value);
                        break;
                    default:
                        block += value;
                        block += '\n';
                        break;
                }
            }
            blocks[(size_t)i] = std::move(block);
        });
    }
    for (auto &t : threads) t.join();

    if (cancel.load()) result.cancelled = true;
    if (perLine) {
        result.lines = std::move(lines);
    } else {
        size_t len = 0;
        for (auto &b : blocks) len += b.size();
        result.text.reserve(len);
        for (auto &b : blocks) result.text += b;
    }
    result.seconds =
        std::chrono::duration<double>(std::chrono::steady_clock::now() - t0)
            .count();
    return result;
}

}  // namespace rsg

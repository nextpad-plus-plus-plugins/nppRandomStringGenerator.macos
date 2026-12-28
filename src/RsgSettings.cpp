// nppRandomStringGenerator.macos — settings store implementation.

#include "RsgSettings.h"

#include <sys/stat.h>

#include <cstdio>
#include <fstream>
#include <sstream>

namespace rsg {

// The upstream resource ini (appversion 1.9.8), with two fixes:
// the symbol set uses the dialog's canonical default (the resource copy had
// a mangled escape), and the sample prefix/suffix ship empty instead of
// "my_prefix"/"my_suffix" so a first Generate isn't silently decorated.
const char *Settings::defaultsText() {
    return "appname=nppRandomStringGenerator\n"
           "appversion=1.9.8\n"
           "NumericUpDownLength=32\n"
           "NumericUpDownQuantity=8\n"
           "CheckboxNumbers=true\n"
           "CheckboxLowercase=true\n"
           "CheckboxUppercase=true\n"
           "CheckboxBeginLetter=true\n"
           "CheckboxSymbols=true\n"
           "TextboxSymbols=!\"#$%&'()*+,-./:;<=>?@[]^_`{|}~\n"
           "CheckboxSimilar=true\n"
           "CheckboxDuplicate=true\n"
           "CheckboxSequential=true\n"
           "TextboxPrefix=\n"
           "TextboxSuffix=\n"
           "RadioButtonNew=true\n"
           "RadioButtonCurrent=false\n"
           "RadioButtonInline=false\n"
           "TextboxSeperator=;\n"
           "CheckboxSaveOnClose=true\n"
           "CheckboxCloseNoMessage=true\n"
           "NumericUpDownRandomMin=16\n"
           "NumericUpDownRandomMax=64\n"
           "CheckboxDoRandom=False\n"
           "CheckboxMTA=True\n"
           "NumericUpDownGUIDQuantity=8\n"
           "ComboBoxGUIDFormat=D\n"
           "TabControl1=0\n"
           "CheckboxDarkMode=True\n"
           "QuickGuidFormat=radioD\n"
           "TextboxReplace={{REPLACE}}\n"
           "RadioButtonReplace=false\n";
}

static void parseInto(std::vector<std::pair<std::string, std::string>> &items,
                      const std::string &text) {
    std::istringstream in(text);
    std::string line;
    while (std::getline(in, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        size_t eq = line.find('=');
        if (eq == std::string::npos || eq == 0) continue;
        items.emplace_back(line.substr(0, eq), line.substr(eq + 1));
    }
}

void Settings::load(const std::string &path, bool reset) {
    _path = path;
    _items.clear();

    std::string text;
    if (!reset) {
        std::ifstream f(path);
        if (f) {
            std::ostringstream ss;
            ss << f.rdbuf();
            text = ss.str();
        }
    }
    if (text.empty()) text = defaultsText();
    parseInto(_items, text);

    // Migration parity: add any default key the file doesn't have yet.
    std::vector<std::pair<std::string, std::string>> defaults;
    parseInto(defaults, defaultsText());
    for (auto &kv : defaults) {
        bool found = false;
        for (auto &have : _items)
            if (have.first == kv.first) { found = true; break; }
        if (!found) _items.push_back(kv);
    }
    set("appname", "nppRandomStringGenerator");
    set("appversion", "1.9.8");

    struct stat st;
    if (reset || stat(path.c_str(), &st) != 0) save();
}

void Settings::save() const {
    if (_path.empty()) return;
    // Ensure the parent directory exists.
    size_t slash = _path.find_last_of('/');
    if (slash != std::string::npos)
        mkdir(_path.substr(0, slash).c_str(), 0755);
    std::ofstream f(_path, std::ios::trunc);
    for (auto &kv : _items) f << kv.first << "=" << kv.second << "\n";
}

std::string Settings::get(const std::string &key, const std::string &fallback) const {
    for (auto &kv : _items)
        if (kv.first == key) return kv.second;
    return fallback;
}

bool Settings::getBool(const std::string &key, bool fallback) const {
    std::string v = get(key, fallback ? "true" : "false");
    return v == "true" || v == "True" || v == "TRUE" || v == "1";
}

int Settings::getInt(const std::string &key, int fallback) const {
    std::string v = get(key);
    if (v.empty()) return fallback;
    return (int)strtol(v.c_str(), nullptr, 10);
}

void Settings::set(const std::string &key, const std::string &value) {
    for (auto &kv : _items)
        if (kv.first == key) { kv.second = value; return; }
    _items.emplace_back(key, value);
}

}  // namespace rsg

// nppRandomStringGenerator.macos — flat key=value settings store.
// Same keys and schema as the Windows plugin's nppRandomStringGenerator.ini
// (appversion 1.9.8). macOS location: plugins/Config/nppRandomStringGenerator/
// nppRandomStringGenerator.ini (the Windows build used %LOCALAPPDATA%\
// CMBSolutions\ — on this host plugin settings belong in the config dir).

#pragma once

#include <string>
#include <vector>

namespace rsg {

class Settings {
public:
    // Loads from `path`, creating it with defaults when missing (or when
    // `reset`). Unknown keys are preserved; keys missing vs. the defaults
    // are added (upstream's version-migration behavior).
    void load(const std::string &path, bool reset = false);
    void save() const;

    std::string get(const std::string &key, const std::string &fallback = "") const;
    bool getBool(const std::string &key, bool fallback = false) const;
    int getInt(const std::string &key, int fallback = 0) const;
    void set(const std::string &key, const std::string &value);
    void setBool(const std::string &key, bool v) { set(key, v ? "true" : "false"); }
    void setInt(const std::string &key, int v) { set(key, std::to_string(v)); }

    const std::string &path() const { return _path; }
    static const char *defaultsText();

private:
    std::vector<std::pair<std::string, std::string>> _items;  // ordered
    std::string _path;
};

}  // namespace rsg

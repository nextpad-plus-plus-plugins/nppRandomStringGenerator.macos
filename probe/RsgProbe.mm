// RsgProbe — in-app probe for nppRandomStringGenerator.macos. NOT part of
// the plugin. Drives the real dialogs end to end: seeded settings, Generate
// to a new document, Inline, Replace, the GUID tab, and Insert GUID at
// cursor. The seeded ini sets CloseNoMessage=true so no completion alert
// (modal) ever appears, and SaveOnClose=false so probe clicks don't persist.
// Writes /tmp/claude-502/g09b-probe/rsg-probe.log + rsg-probe-done.
//
// Compile:
//   clang++ -std=c++17 -fobjc-arc -ObjC++ -dynamiclib -O2 -arch arm64 -arch x86_64 \
//     -I ../../notepad-plus-plus-macos/src -I ../../notepad-plus-plus-macos/scintilla/include \
//     -framework Cocoa probe/RsgProbe.mm -o probe/RsgProbe.dylib

#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <string>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"

#define IDM_FILE_NEW   41001
#define IDM_FILE_CLOSE 41003
static const char *kDir = "/tmp/claude-502/g09b-probe";

static NppData g_npp;
static FuncItem g_item[1];
static FILE *g_log = nullptr;
static int g_pass = 0, g_fail = 0;
static NSTimer *g_pump = nil;
static int g_pending = -1;
static CFAbsoluteTime g_due = 0;
static bool g_inPump = false;

static intptr_t npp(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, m, w, l);
}
static intptr_t sci(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._scintillaMainHandle, m, w, l);
}
static void logf(const char *fmt, ...) {
    if (!g_log) return;
    va_list a; va_start(a, fmt); vfprintf(g_log, fmt, a); va_end(a);
    fputc('\n', g_log); fflush(g_log);
}
static void check(bool ok, const char *what) {
    (ok ? g_pass : g_fail)++;
    logf("[%s] %s", ok ? "PASS" : "FAIL", what);
}
static void next(int s, double d) { g_pending = s; g_due = CFAbsoluteTimeGetCurrent() + d; }
static void finish() {
    logf("RESULT: %s (%d pass, %d fail)", g_fail ? "FAILURES" : "ALL PASS", g_pass, g_fail);
    if (g_log) fclose(g_log); g_log = nullptr;
    char p[256]; snprintf(p, sizeof(p), "%s/rsg-probe-done", kDir);
    FILE *f = fopen(p, "w"); if (f) fclose(f);
    [g_pump invalidate]; g_pump = nil;
}

static bool menuItemExists(const char *plugin, const char *item) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        if (![top.submenu.title isEqualToString:@"Plugins"]) continue;
        for (NSMenuItem *p in top.submenu.itemArray) {
            if (![p.title isEqualToString:@(plugin)]) continue;
            for (NSMenuItem *c in p.submenu.itemArray)
                if ([c.title isEqualToString:@(item)]) return true;
        }
    }
    return false;
}
static bool invokeMenu(const char *plugin, const char *item) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        if (![top.submenu.title isEqualToString:@"Plugins"]) continue;
        for (NSMenuItem *p in top.submenu.itemArray) {
            if (![p.title isEqualToString:@(plugin)]) continue;
            NSMenu *sub = p.submenu;
            for (NSInteger i = 0; i < (NSInteger)sub.itemArray.count; ++i)
                if ([sub.itemArray[(NSUInteger)i].title isEqualToString:@(item)]) {
                    [sub performActionForItemAtIndex:i];
                    return true;
                }
        }
    }
    return false;
}

static NSWindow *findWindow(NSString *title) {
    for (NSWindow *w in NSApp.windows)
        if ([w.title isEqualToString:title] && w.isVisible) return w;
    return nil;
}
static NSButton *findButtonPrefix(NSView *root, NSString *prefix) {
    if ([root isKindOfClass:[NSButton class]] &&
        [((NSButton *)root).title hasPrefix:prefix])
        return (NSButton *)root;
    for (NSView *sub in root.subviews) {
        NSButton *hit = findButtonPrefix(sub, prefix);
        if (hit) return hit;
    }
    return nil;
}
static NSTabView *findTabView(NSView *root) {
    if ([root isKindOfClass:[NSTabView class]]) return (NSTabView *)root;
    for (NSView *sub in root.subviews) {
        NSTabView *hit = findTabView(sub);
        if (hit) return hit;
    }
    return nil;
}
// The quantity field: editable text field whose current value matches `value`.
static NSTextField *findFieldWithValue(NSView *root, NSString *value) {
    if ([root isKindOfClass:[NSTextField class]]) {
        NSTextField *f = (NSTextField *)root;
        if (f.isEditable && [f.stringValue isEqualToString:value]) return f;
    }
    for (NSView *sub in root.subviews) {
        NSTextField *hit = findFieldWithValue(sub, value);
        if (hit) return hit;
    }
    return nil;
}

static std::string docText() {
    intptr_t len = sci(SCI_GETLENGTH);
    std::string s((size_t)len + 1, 0);
    sci(SCI_GETTEXT, (uintptr_t)len + 1, (intptr_t)s.data());
    s.resize(strlen(s.c_str()));
    return s;
}
static std::string docLine(int i) {
    std::string t = docText();
    std::string cur;
    int n = 0;
    for (char c : t) {
        if (c == '\n') {
            if (n == i) return cur;
            n++;
            cur.clear();
        } else if (c != '\r') {
            cur.push_back(c);
        }
    }
    return n == i ? cur : "";
}
static bool isHex32(const std::string &s) {
    if (s.size() != 32) return false;
    for (char c : s)
        if (!isxdigit((unsigned char)c) || (isalpha((unsigned char)c) && isupper((unsigned char)c)))
            return false;
    return true;
}
static void closeOwnTab() {
    sci(SCI_SETSAVEPOINT);
    npp(NPPM_MENUCOMMAND, 0, IDM_FILE_CLOSE);
}

// Known pool for the seeded config: digits+letters minus similar chars.
static bool fromExpectedPool(const std::string &v) {
    static const char *kSimilar = "iI1lLoO0|!jJ";
    for (char c : v) {
        if (!isalnum((unsigned char)c)) return false;
        if (strchr(kSimilar, c)) return false;
    }
    return true;
}

static void seedIni() {
    char cfgDir[2048] = {0};
    npp(NPPM_GETPLUGINSCONFIGDIR, sizeof(cfgDir), (intptr_t)cfgDir);
    char dir[2304];
    snprintf(dir, sizeof(dir), "%s/nppRandomStringGenerator", cfgDir);
    mkdir(dir, 0755);
    char path[2560];
    snprintf(path, sizeof(path), "%s/nppRandomStringGenerator.ini", dir);
    FILE *f = fopen(path, "w");
    if (!f) { check(false, "seed ini"); return; }
    fputs("appname=nppRandomStringGenerator\n"
          "appversion=1.9.8\n"
          "NumericUpDownLength=12\n"
          "NumericUpDownQuantity=5\n"
          "CheckboxNumbers=true\n"
          "CheckboxLowercase=true\n"
          "CheckboxUppercase=true\n"
          "CheckboxBeginLetter=true\n"
          "CheckboxSymbols=false\n"
          "TextboxSymbols=\n"
          "CheckboxSimilar=true\n"
          "CheckboxDuplicate=true\n"
          "CheckboxSequential=true\n"
          "TextboxPrefix=\n"
          "TextboxSuffix=\n"
          "RadioButtonNew=true\n"
          "RadioButtonCurrent=false\n"
          "RadioButtonInline=false\n"
          "RadioButtonReplace=false\n"
          "TextboxSeperator=;\n"
          "CheckboxSaveOnClose=false\n"
          "CheckboxCloseNoMessage=true\n"
          "NumericUpDownRandomMin=16\n"
          "NumericUpDownRandomMax=64\n"
          "CheckboxDoRandom=false\n"
          "NumericUpDownGUIDQuantity=5\n"
          "ComboBoxGUIDFormat=D\n"
          "TabControl1=0\n"
          "QuickGuidFormat=radioN\n"
          "TextboxReplace={{REPLACE}}\n",
          f);
    fclose(f);
    check(true, "seeded nppRandomStringGenerator.ini (qty 5, len 12, no alerts)");
}

static bool clickGenerate(NSWindow *w) {
    NSButton *gen = findButtonPrefix(w.contentView, @"Generate");
    if (!gen) return false;
    [gen performClick:nil];
    return true;
}

static void step(int s) {
    switch (s) {
    case 0: {
        check(menuItemExists("nppRandomStringGenerator", "Config & Generate"),
              "menu 'Config & Generate' present (mnemonic stripped)");
        check(menuItemExists("nppRandomStringGenerator", "Insert GUID at cursor"),
              "menu 'Insert GUID at cursor' present");
        check(menuItemExists("nppRandomStringGenerator", "About"), "menu 'About' present");
        seedIni();
        check(invokeMenu("nppRandomStringGenerator", "Config & Generate"),
              "menu 'Config & Generate' invoked");
        next(1, 1.0);
        break;
    }
    case 1: {  // new-document generation
        NSWindow *w = findWindow(@"Config & Generate");
        check(w != nil, "Config & Generate window open");
        if (!w) { finish(); return; }
        check(findFieldWithValue(w.contentView, @"5") != nil,
              "quantity prefilled 5 from seeded ini");
        check(clickGenerate(w), "Generate clicked (New document)");
        next(2, 1.5);
        break;
    }
    case 2: {
        check(findWindow(@"Config & Generate") == nil, "window closed itself");
        std::string l0 = docLine(0), l4 = docLine(4);
        char line[160];
        snprintf(line, sizeof(line), "5 values of 12 chars in new doc (l0='%s')", l0.c_str());
        check(l0.size() == 12 && l4.size() == 12 && docLine(5).empty(), line);
        check(fromExpectedPool(l0) && isalpha((unsigned char)l0[0]),
              "value from pool, begins with a letter, no similar chars");
        closeOwnTab();
        next(3, 0.8);
        break;
    }
    case 3: {  // inline mode
        npp(NPPM_MENUCOMMAND, 0, IDM_FILE_NEW);
        next(4, 0.8);
        break;
    }
    case 4: {
        sci(SCI_SETTEXT, 0, (intptr_t)"alpha\nbeta\ngamma");
        check(invokeMenu("nppRandomStringGenerator", "Config & Generate"),
              "dialog reopened for Inline");
        next(5, 1.0);
        break;
    }
    case 5: {
        NSWindow *w = findWindow(@"Config & Generate");
        NSButton *inlineRadio =
            w ? findButtonPrefix(w.contentView, @"Current document, append") : nil;
        check(inlineRadio != nil, "Inline radio found");
        if (inlineRadio) [inlineRadio performClick:nil];
        check(w && clickGenerate(w), "Generate clicked (Inline)");
        next(6, 1.5);
        break;
    }
    case 6: {
        std::string l0 = docLine(0), l2 = docLine(2);
        char line[200];
        snprintf(line, sizeof(line), "inline appended ';'+12 chars per line (l0='%s')",
                 l0.c_str());
        check(l0.rfind("alpha;", 0) == 0 && l0.size() == 6 + 12, line);
        check(l2.rfind("gamma;", 0) == 0 && l2.size() == 6 + 12,
              "last line transformed too");
        closeOwnTab();
        next(7, 0.8);
        break;
    }
    case 7: {  // replace mode
        npp(NPPM_MENUCOMMAND, 0, IDM_FILE_NEW);
        next(8, 0.8);
        break;
    }
    case 8: {
        sci(SCI_SETTEXT, 0, (intptr_t)"x {{REPLACE}} y\nplain");
        check(invokeMenu("nppRandomStringGenerator", "Config & Generate"),
              "dialog reopened for Replace");
        next(9, 1.0);
        break;
    }
    case 9: {
        NSWindow *w = findWindow(@"Config & Generate");
        NSButton *replRadio =
            w ? findButtonPrefix(w.contentView, @"Current document, replace") : nil;
        check(replRadio != nil, "Replace radio found");
        if (replRadio) [replRadio performClick:nil];
        check(w && clickGenerate(w), "Generate clicked (Replace)");
        next(10, 1.5);
        break;
    }
    case 10: {
        std::string l0 = docLine(0);
        char line[200];
        snprintf(line, sizeof(line), "placeholder replaced (l0='%s')", l0.c_str());
        check(l0.find("{{REPLACE}}") == std::string::npos &&
              l0.rfind("x ", 0) == 0 && l0.size() == 2 + 12 + 2 &&
              l0.substr(l0.size() - 2) == " y", line);
        check(docLine(1) == "plain", "token-free line untouched");
        closeOwnTab();
        next(11, 0.8);
        break;
    }
    case 11: {  // GUID tab
        check(invokeMenu("nppRandomStringGenerator", "Config & Generate"),
              "dialog reopened for GUIDs");
        next(12, 1.0);
        break;
    }
    case 12: {
        NSWindow *w = findWindow(@"Config & Generate");
        NSTabView *tabs = w ? findTabView(w.contentView) : nil;
        check(tabs != nil, "tab view found");
        if (tabs) [tabs selectTabViewItemAtIndex:1];
        check(w && clickGenerate(w), "Generate clicked (GUID tab, format D)");
        next(13, 1.5);
        break;
    }
    case 13: {
        std::string l0 = docLine(0);
        bool shape = l0.size() == 36 && l0[8] == '-' && l0[13] == '-' &&
                     l0[18] == '-' && l0[23] == '-' && l0[14] == '4';
        char line[160];
        snprintf(line, sizeof(line), "5 D-format v4 GUIDs generated (l0='%s')", l0.c_str());
        check(shape && docLine(4).size() == 36 && docLine(5).empty(), line);
        closeOwnTab();
        next(14, 0.8);
        break;
    }
    case 14: {  // Insert GUID at cursor
        npp(NPPM_MENUCOMMAND, 0, IDM_FILE_NEW);
        next(15, 0.8);
        break;
    }
    case 15: {
        check(invokeMenu("nppRandomStringGenerator", "Insert GUID at cursor"),
              "menu 'Insert GUID at cursor' invoked");
        next(16, 1.0);
        break;
    }
    case 16: {
        NSWindow *w = findWindow(@"Insert Guid");
        check(w != nil, "Insert Guid window open");
        // Seeded QuickGuidFormat=radioN → the N radio must be preselected.
        NSButton *n = w ? findButtonPrefix(w.contentView, @"N: ") : nil;
        check(n && n.state == NSControlStateValueOn,
              "N format preselected from QuickGuidFormat");
        NSButton *ok = w ? findButtonPrefix(w.contentView, @"OK") : nil;
        if (ok) [ok performClick:nil];
        next(17, 1.0);
        break;
    }
    case 17: {
        std::string t = docText();
        char line[160];
        snprintf(line, sizeof(line), "32-hex GUID inserted at cursor (got '%s')", t.c_str());
        check(isHex32(t), line);
        check(findWindow(@"Insert Guid") == nil, "Insert Guid window closed on OK");
        closeOwnTab();
        next(18, 0.8);
        break;
    }
    case 18: finish(); break;
    }
}

static void pump() {
    if (g_inPump) return;
    g_inPump = true;
    if (g_pending >= 0 && CFAbsoluteTimeGetCurrent() >= g_due) {
        int s = g_pending; g_pending = -1; step(s);
    }
    g_inPump = false;
}

extern "C" {
NPP_EXPORT void setInfo(struct NppData d) { g_npp = d; }
NPP_EXPORT const char *getName() { return "RsgProbe"; }
static void noop() {}
NPP_EXPORT FuncItem *getFuncsArray(int *n) {
    strncpy(g_item[0]._itemName, "RsgProbe (no-op)", sizeof(g_item[0]._itemName) - 1);
    g_item[0]._pFunc = &noop;
    *n = 1;
    return g_item;
}
NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n || n->nmhdr.code != NPPN_READY) return;
    mkdir("/tmp/claude-502", 0755); mkdir(kDir, 0755);
    char p[256]; snprintf(p, sizeof(p), "%s/rsg-probe.log", kDir);
    g_log = fopen(p, "w");
    logf("RsgProbe start");
    g_pump = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *) { pump(); }];
    [NSRunLoop.mainRunLoop addTimer:g_pump forMode:NSRunLoopCommonModes];
    next(0, 3.0);
}
NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }
NPP_EXPORT int isUnicode() { return 1; }
}

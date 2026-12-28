// nppRandomStringGenerator.macos — macOS port of nppRandomStringGenerator
// (original Windows plugin by Maurice / CMBSolutions, MIT,
// https://github.com/cmbsolutions/nppRandomStringGenerator — C#/WinForms;
// this port is a native rewrite against the Nextpad++ macOS plugin API).
//
// Menu parity with Main.cs (mnemonics stripped — this host shows FuncItem
// names verbatim): "Config & Generate", "Insert GUID at cursor", "About".
// Settings live in plugins/Config/nppRandomStringGenerator/
// nppRandomStringGenerator.ini (the Windows build used %LOCALAPPDATA%).

#import <Cocoa/Cocoa.h>

#include "NppPluginInterfaceMac.h"
#include "Scintilla.h"

#import "RsgDialogs.h"

#include <cstring>
#include <string>
#include <sys/stat.h>

#define PLUGIN_NAME "nppRandomStringGenerator"
static const int NB_FUNC = 3;

static NppData nppData;
static FuncItem funcItem[NB_FUNC];

static std::string iniPath(void) {
    char buf[2048] = {0};
    nppData._sendMessage(nppData._nppHandle, NPPM_GETPLUGINSCONFIGDIR,
                         sizeof(buf), (intptr_t)buf);
    if (!buf[0]) return "";
    std::string dir = std::string(buf) + "/" PLUGIN_NAME;
    mkdir(dir.c_str(), 0755);
    return dir + "/nppRandomStringGenerator.ini";
}

static void cmdConfigAndGenerate(void) { rsgShowConfigAndGenerate(nppData, iniPath()); }
static void cmdInsertGuid(void) { rsgShowInsertGuid(nppData, iniPath()); }
static void cmdAbout(void) { rsgShowAbout(); }

extern "C" {

NPP_EXPORT void setInfo(struct NppData data) { nppData = data; }

NPP_EXPORT const char *getName() { return PLUGIN_NAME; }

NPP_EXPORT FuncItem *getFuncsArray(int *count) {
    auto setItem = [](int i, const char *name, PFUNCPLUGINCMD fn) {
        std::strncpy(funcItem[i]._itemName, name, sizeof(funcItem[i]._itemName) - 1);
        funcItem[i]._pFunc = fn;
        funcItem[i]._init2Check = false;
        funcItem[i]._pShKey = nullptr;
    };
    setItem(0, "Config & Generate", &cmdConfigAndGenerate);
    setItem(1, "Insert GUID at cursor", &cmdInsertGuid);
    setItem(2, "About", &cmdAbout);
    *count = NB_FUNC;
    return funcItem;
}

NPP_EXPORT void beNotified(SCNotification *notification) { (void)notification; }

NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }

NPP_EXPORT int isUnicode() { return 1; }

}  // extern "C"

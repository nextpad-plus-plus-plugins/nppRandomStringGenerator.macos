// nppRandomStringGenerator.macos — dialogs.
#pragma once

#import <Cocoa/Cocoa.h>

#include <string>

#include "NppPluginInterfaceMac.h"

void rsgShowConfigAndGenerate(const NppData &npp, const std::string &iniPath);
void rsgShowInsertGuid(const NppData &npp, const std::string &iniPath);
void rsgShowAbout(void);

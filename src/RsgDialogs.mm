// nppRandomStringGenerator.macos — dialog implementations.
//
// Ports Forms/ConfigAndGenerate.cs and Forms/InsertGuid.cs. Both windows are
// floating (non-modal) AppKit windows rather than WinForms ShowDialog modals
// — a deliberate, documented divergence that keeps the editor reachable and
// probe/automation friendly. Control semantics match the Windows dialog:
// the same settings keys, the same enable/disable coupling, the same
// generation flow (Generate disables itself, Cancel becomes active, a timing
// message appears unless "Close form when completed" is checked, settings
// save when "Save on close" is checked, and the window closes afterwards).
//
// All Scintilla traffic happens on the main thread; worker threads only
// compute (fleet rule: off-main host sends crash).

#import "RsgDialogs.h"

#include "Scintilla.h"

#include "RsgGenerator.h"
#include "RsgSettings.h"

#include <atomic>
#include <memory>
#include <string>
#include <vector>

// ── host helpers ────────────────────────────────────────────────────────────

static NppData gNpp;

static intptr_t nppMsg(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return gNpp._sendMessage(gNpp._nppHandle, m, w, l);
}
static uintptr_t currentSciHandle(void) {
    int which = 0;
    nppMsg(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    return which == 1 ? gNpp._scintillaSecondHandle : gNpp._scintillaMainHandle;
}
static intptr_t sci(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return gNpp._sendMessage(currentSciHandle(), m, w, l);
}
static std::string sciAllText(void) {
    intptr_t len = sci(SCI_GETLENGTH);
    std::string s((size_t)len + 1, 0);
    sci(SCI_GETTEXT, (uintptr_t)len + 1, (intptr_t)s.data());
    s.resize((size_t)len);
    return s;
}
static std::string docEol(void) {
    switch (sci(SCI_GETEOLMODE)) {
        case SC_EOL_CRLF: return "\r\n";
        case SC_EOL_CR: return "\r";
        default: return "\n";
    }
}

// ── small control factories (fixed-frame layout like the WinForms source) ──

static NSTextField *mkLabel(NSView *p, NSRect r, NSString *text) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.frame = r;
    l.font = [NSFont systemFontOfSize:12];
    [p addSubview:l];
    return l;
}
static NSButton *mkCheck(NSView *p, NSRect r, NSString *text, id t, SEL a) {
    NSButton *b = [NSButton checkboxWithTitle:text target:t action:a];
    b.frame = r;
    b.font = [NSFont systemFontOfSize:12];
    [p addSubview:b];
    return b;
}
static NSButton *mkRadio(NSView *p, NSRect r, NSString *text, id t, SEL a) {
    NSButton *b = [NSButton radioButtonWithTitle:text target:t action:a];
    b.frame = r;
    b.font = [NSFont systemFontOfSize:12];
    [p addSubview:b];
    return b;
}
static NSTextField *mkField(NSView *p, NSRect r, NSString *text) {
    NSTextField *f = [[NSTextField alloc] initWithFrame:r];
    f.stringValue = text ?: @"";
    f.font = [NSFont systemFontOfSize:12];
    [p addSubview:f];
    return f;
}
static NSButton *mkButton(NSView *p, NSRect r, NSString *title, id t, SEL a) {
    NSButton *b = [NSButton buttonWithTitle:title target:t action:a];
    b.frame = r;
    [p addSubview:b];
    return b;
}
static int clampInt(NSTextField *f, int lo, int hi) {
    int v = (int)strtol(f.stringValue.UTF8String ?: "0", NULL, 10);
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}

// ── Config & Generate ───────────────────────────────────────────────────────

@interface RsgGenerateController : NSObject <NSWindowDelegate, NSTextFieldDelegate>
@property(nonatomic, strong) NSWindow *window;
// Random strings tab
@property(nonatomic, strong) NSTextField *lengthField, *quantityField;
@property(nonatomic, strong) NSTextField *randomMinField, *randomMaxField;
@property(nonatomic, strong) NSButton *doRandomCheck;
@property(nonatomic, strong) NSButton *numbersCheck, *lowercaseCheck, *uppercaseCheck;
@property(nonatomic, strong) NSButton *symbolsCheck, *beginLetterCheck, *similarCheck;
@property(nonatomic, strong) NSButton *duplicateCheck, *sequentialCheck;
@property(nonatomic, strong) NSTextField *symbolsField, *prefixField, *suffixField;
@property(nonatomic, strong) NSTextField *coresField;
// GUID tab
@property(nonatomic, strong) NSPopUpButton *guidFormatPopup;
@property(nonatomic, strong) NSTextField *guidQuantityField, *guidInfoLabel;
// Shared
@property(nonatomic, strong) NSTabView *tabs;
@property(nonatomic, strong) NSButton *radioNew, *radioCurrent, *radioInline, *radioReplace;
@property(nonatomic, strong) NSTextField *separatorField, *replaceField, *occurrencesLabel;
@property(nonatomic, strong) NSButton *saveOnCloseCheck, *closeNoMessageCheck;
@property(nonatomic, strong) NSButton *generateButton, *cancelButton;
@property(nonatomic, strong) NSProgressIndicator *spinner;
@end

static RsgGenerateController *sGenerate = nil;
static std::string sIniPath;

@implementation RsgGenerateController {
    rsg::Settings _settings;
    std::shared_ptr<std::atomic<bool>> _cancelFlag;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _settings.load(sIniPath);

    NSRect frame = NSMakeRect(0, 0, 600, 648);
    NSWindow *w = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    w.title = @"Config & Generate";
    w.releasedWhenClosed = NO;
    w.delegate = self;
    self.window = w;
    NSView *root = w.contentView;

    // ── tabs ──
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(12, 236, 576, 402)];
    self.tabs = tabs;
    [root addSubview:tabs];

    NSTabViewItem *randomTab = [[NSTabViewItem alloc] initWithIdentifier:@"random"];
    randomTab.label = @"Random strings";
    NSView *rv = [[NSView alloc] initWithFrame:NSZeroRect];
    randomTab.view = rv;
    [tabs addTabViewItem:randomTab];

    NSTabViewItem *guidTab = [[NSTabViewItem alloc] initWithIdentifier:@"guid"];
    guidTab.label = @"GUID's";
    NSView *gv = [[NSView alloc] initWithFrame:NSZeroRect];
    guidTab.view = gv;
    [tabs addTabViewItem:guidTab];

    // ── Random strings tab (top-down rows) ──
    CGFloat y = 336, L = 10, C = 210;  // label column / control column
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"String length:");
    self.lengthField = mkField(rv, NSMakeRect(C, y - 2, 70, 22), @"32");
    mkLabel(rv, NSMakeRect(C + 78, y, 130, 18), @"(min:2, max:256)");

    y -= 30;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Random length:");
    self.doRandomCheck = mkCheck(rv, NSMakeRect(C, y - 1, 86, 20), @"between",
                                 self, @selector(doRandomChanged:));
    self.randomMinField = mkField(rv, NSMakeRect(C + 88, y - 2, 56, 22), @"16");
    mkLabel(rv, NSMakeRect(C + 150, y, 32, 18), @"and");
    self.randomMaxField = mkField(rv, NSMakeRect(C + 184, y - 2, 56, 22), @"64");

    y -= 30;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Quantity:");
    self.quantityField = mkField(rv, NSMakeRect(C, y - 2, 90, 22), @"8");
    self.quantityField.delegate = self;
    mkLabel(rv, NSMakeRect(C + 98, y, 170, 18), @"(min:1, max:4.096.000)");

    struct Row { NSString *label, *hint; __strong NSButton **check; };
    y -= 30;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Include numbers:");
    self.numbersCheck = mkCheck(rv, NSMakeRect(C, y - 1, 320, 20), @"( e.g. 123456 )", nil, nil);
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 196, 18), @"Include Lowercase Characters:");
    self.lowercaseCheck = mkCheck(rv, NSMakeRect(C, y - 1, 320, 20), @"( e.g. abcdefgh )",
                                  self, @selector(letterChecksChanged:));
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 196, 18), @"Include Uppercase Characters:");
    self.uppercaseCheck = mkCheck(rv, NSMakeRect(C, y - 1, 320, 20), @"( e.g. ABCDEFGH )",
                                  self, @selector(letterChecksChanged:));
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Include Symbols:");
    self.symbolsCheck = mkCheck(rv, NSMakeRect(C, y - 1, 24, 20), @"", nil, nil);
    self.symbolsField = mkField(rv, NSMakeRect(C + 26, y - 2, 240, 22),
                                @"!\"#$%&'()*+,-./:;<=>?@[]^_`{|}~");
    mkButton(rv, NSMakeRect(C + 272, y - 5, 68, 26), @"Reset", self, @selector(resetSymbols:));
    y -= 28;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Begin With A Letter:");
    self.beginLetterCheck = mkCheck(rv, NSMakeRect(C, y - 1, 340, 20),
                                    @"( don't begin with a number or symbol )",
                                    self, @selector(letterChecksChanged:));
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"No Similar Characters:");
    self.similarCheck = mkCheck(rv, NSMakeRect(C, y - 1, 356, 20),
                                @"( don't use characters like i, l, 1, L, o, 0, O, etc. )", nil, nil);
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"No Duplicate Characters:");
    self.duplicateCheck = mkCheck(rv, NSMakeRect(C, y - 1, 356, 20),
                                  @"( don't use same characters, e.g.  aabb, 9955 )", nil, nil);
    y -= 26;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"No Sequential Characters:");
    self.sequentialCheck = mkCheck(rv, NSMakeRect(C, y - 1, 356, 20),
                                   @"( don't use sequential characters, e.g. abc, 789 )", nil, nil);
    y -= 30;
    mkLabel(rv, NSMakeRect(L, y, 60, 18), @"Prefix:");
    self.prefixField = mkField(rv, NSMakeRect(70, y - 2, 170, 22), @"");
    mkLabel(rv, NSMakeRect(260, y, 60, 18), @"Suffix:");
    self.suffixField = mkField(rv, NSMakeRect(320, y - 2, 170, 22), @"");
    y -= 30;
    mkLabel(rv, NSMakeRect(L, y, 190, 18), @"Processor cores:");
    int ncpu = (int)[[NSProcessInfo processInfo] activeProcessorCount];
    self.coresField = mkField(rv, NSMakeRect(C, y - 2, 56, 22),
                              [NSString stringWithFormat:@"%d", ncpu / 2 > 0 ? ncpu / 2 : 1]);
    mkLabel(rv, NSMakeRect(C + 64, y, 160, 18),
            [NSString stringWithFormat:@"(max:%d)", ncpu]);

    // ── GUID tab ──
    CGFloat gy = 330;
    mkLabel(gv, NSMakeRect(10, gy, 120, 18), @"Output format:");
    NSPopUpButton *fmt = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(140, gy - 4, 90, 26)];
    [fmt addItemsWithTitles:@[ @"N", @"D", @"B", @"P", @"X" ]];
    fmt.target = self;
    fmt.action = @selector(guidFormatChanged:);
    [gv addSubview:fmt];
    self.guidFormatPopup = fmt;
    gy -= 34;
    mkLabel(gv, NSMakeRect(10, gy, 120, 18), @"Quantity:");
    self.guidQuantityField = mkField(gv, NSMakeRect(140, gy - 2, 90, 22), @"8");
    mkLabel(gv, NSMakeRect(238, gy, 180, 18), @"(min:1, max:4.096.000)");
    gy -= 120;
    NSTextField *info = mkLabel(gv, NSMakeRect(10, gy, 540, 110), @"");
    info.lineBreakMode = NSLineBreakByWordWrapping;
    info.usesSingleLineMode = NO;
    [info setMaximumNumberOfLines:6];
    self.guidInfoLabel = info;

    // ── shared bottom: Generate to: ──
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(12, 92, 576, 136)];
    box.title = @"Generate to:";
    [root addSubview:box];
    NSView *bv = box.contentView;
    CGFloat by = 88;
    self.radioNew = mkRadio(bv, NSMakeRect(10, by, 200, 20), @"New document",
                            self, @selector(outputModeChanged:));
    self.radioCurrent = mkRadio(bv, NSMakeRect(10, by - 26, 280, 20),
                                @"Current document, add to bottom",
                                self, @selector(outputModeChanged:));
    self.radioInline = mkRadio(bv, NSMakeRect(10, by - 52, 290, 20),
                               @"Current document, append to each line with seperator:",
                               self, @selector(outputModeChanged:));
    self.radioInline.frame = NSMakeRect(10, by - 52, 360, 20);
    self.separatorField = mkField(bv, NSMakeRect(376, by - 54, 60, 22), @";");
    self.radioReplace = mkRadio(bv, NSMakeRect(10, by - 78, 290, 20),
                                @"Current document, replace placeholder:",
                                self, @selector(outputModeChanged:));
    self.replaceField = mkField(bv, NSMakeRect(300, by - 80, 140, 22), @"{{REPLACE}}");
    self.replaceField.delegate = self;
    self.occurrencesLabel = mkLabel(bv, NSMakeRect(448, by - 78, 118, 18), @"0 occurrences");

    // ── footer ──
    self.saveOnCloseCheck = mkCheck(root, NSMakeRect(16, 60, 130, 20), @"Save on close", nil, nil);
    self.closeNoMessageCheck = mkCheck(root, NSMakeRect(156, 60, 220, 20),
                                       @"Close form when completed", nil, nil);
    mkButton(root, NSMakeRect(430, 54, 150, 28), @"Reload settings", self, @selector(reloadSettings:));

    self.generateButton = mkButton(root, NSMakeRect(372, 14, 110, 32), @"Generate",
                                   self, @selector(generateClicked:));
    self.cancelButton = mkButton(root, NSMakeRect(484, 14, 100, 32), @"Cancel",
                                 self, @selector(cancelClicked:));
    self.cancelButton.enabled = NO;
    NSProgressIndicator *spin =
        [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(340, 20, 20, 20)];
    spin.style = NSProgressIndicatorStyleSpinning;
    spin.displayedWhenStopped = NO;
    [root addSubview:spin];
    self.spinner = spin;

    [self loadControlsFromSettings];
    [self guidFormatChanged:nil];
    [self outputModeChanged:nil];
    [self doRandomChanged:nil];
    [w center];
    return self;
}

// ── settings <-> controls (same keys as the Windows ini) ──────────────────

- (void)loadControlsFromSettings {
    rsg::Settings &s = _settings;
    self.lengthField.stringValue = @(s.getInt("NumericUpDownLength", 32)).stringValue;
    self.quantityField.stringValue = @(s.getInt("NumericUpDownQuantity", 8)).stringValue;
    self.randomMinField.stringValue = @(s.getInt("NumericUpDownRandomMin", 16)).stringValue;
    self.randomMaxField.stringValue = @(s.getInt("NumericUpDownRandomMax", 64)).stringValue;
    self.guidQuantityField.stringValue = @(s.getInt("NumericUpDownGUIDQuantity", 8)).stringValue;
    self.doRandomCheck.state = s.getBool("CheckboxDoRandom") ? NSControlStateValueOn : NSControlStateValueOff;
    self.numbersCheck.state = s.getBool("CheckboxNumbers", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.lowercaseCheck.state = s.getBool("CheckboxLowercase", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.uppercaseCheck.state = s.getBool("CheckboxUppercase", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.symbolsCheck.state = s.getBool("CheckboxSymbols", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.beginLetterCheck.state = s.getBool("CheckboxBeginLetter", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.similarCheck.state = s.getBool("CheckboxSimilar", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.duplicateCheck.state = s.getBool("CheckboxDuplicate", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.sequentialCheck.state = s.getBool("CheckboxSequential", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.saveOnCloseCheck.state = s.getBool("CheckboxSaveOnClose", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.closeNoMessageCheck.state = s.getBool("CheckboxCloseNoMessage", true) ? NSControlStateValueOn : NSControlStateValueOff;
    self.symbolsField.stringValue = [NSString stringWithUTF8String:s.get("TextboxSymbols", "!\"#$%&'()*+,-./:;<=>?@[]^_`{|}~").c_str()] ?: @"";
    self.prefixField.stringValue = [NSString stringWithUTF8String:s.get("TextboxPrefix").c_str()] ?: @"";
    self.suffixField.stringValue = [NSString stringWithUTF8String:s.get("TextboxSuffix").c_str()] ?: @"";
    self.separatorField.stringValue = [NSString stringWithUTF8String:s.get("TextboxSeperator", ";").c_str()] ?: @";";
    self.replaceField.stringValue = [NSString stringWithUTF8String:s.get("TextboxReplace", "{{REPLACE}}").c_str()] ?: @"";
    [self.guidFormatPopup selectItemWithTitle:[NSString stringWithUTF8String:s.get("ComboBoxGUIDFormat", "D").c_str()] ?: @"D"];
    if (self.guidFormatPopup.indexOfSelectedItem < 0) [self.guidFormatPopup selectItemWithTitle:@"D"];

    if (s.getBool("RadioButtonReplace")) self.radioReplace.state = NSControlStateValueOn;
    else if (s.getBool("RadioButtonInline")) self.radioInline.state = NSControlStateValueOn;
    else if (s.getBool("RadioButtonCurrent")) self.radioCurrent.state = NSControlStateValueOn;
    else self.radioNew.state = NSControlStateValueOn;

    NSInteger tab = s.getInt("TabControl1", 0);
    if (tab >= 0 && tab < self.tabs.numberOfTabViewItems)
        [self.tabs selectTabViewItemAtIndex:tab];
}

- (void)saveControlsToSettings {
    rsg::Settings &s = _settings;
    s.setInt("NumericUpDownLength", clampInt(self.lengthField, 2, 256));
    s.setInt("NumericUpDownQuantity", clampInt(self.quantityField, 1, 4096000));
    s.setInt("NumericUpDownRandomMin", clampInt(self.randomMinField, 2, 255));
    s.setInt("NumericUpDownRandomMax", clampInt(self.randomMaxField, 3, 256));
    s.setInt("NumericUpDownGUIDQuantity", clampInt(self.guidQuantityField, 1, 4096000));
    s.setBool("CheckboxDoRandom", self.doRandomCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxNumbers", self.numbersCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxLowercase", self.lowercaseCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxUppercase", self.uppercaseCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxSymbols", self.symbolsCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxBeginLetter", self.beginLetterCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxSimilar", self.similarCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxDuplicate", self.duplicateCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxSequential", self.sequentialCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxSaveOnClose", self.saveOnCloseCheck.state == NSControlStateValueOn);
    s.setBool("CheckboxCloseNoMessage", self.closeNoMessageCheck.state == NSControlStateValueOn);
    s.set("TextboxSymbols", self.symbolsField.stringValue.UTF8String ?: "");
    s.set("TextboxPrefix", self.prefixField.stringValue.UTF8String ?: "");
    s.set("TextboxSuffix", self.suffixField.stringValue.UTF8String ?: "");
    s.set("TextboxSeperator", self.separatorField.stringValue.UTF8String ?: "");
    s.set("TextboxReplace", self.replaceField.stringValue.UTF8String ?: "");
    s.set("ComboBoxGUIDFormat", self.guidFormatPopup.titleOfSelectedItem.UTF8String ?: "D");
    s.setBool("RadioButtonNew", self.radioNew.state == NSControlStateValueOn);
    s.setBool("RadioButtonCurrent", self.radioCurrent.state == NSControlStateValueOn);
    s.setBool("RadioButtonInline", self.radioInline.state == NSControlStateValueOn);
    s.setBool("RadioButtonReplace", self.radioReplace.state == NSControlStateValueOn);
    s.setInt("TabControl1", (int)[self.tabs indexOfTabViewItem:self.tabs.selectedTabViewItem]);
    s.save();
}

// ── control coupling (upstream event handlers) ─────────────────────────────

- (void)letterChecksChanged:(id)sender {
    if (self.lowercaseCheck.state != NSControlStateValueOn &&
        self.uppercaseCheck.state != NSControlStateValueOn)
        self.beginLetterCheck.state = NSControlStateValueOff;
}

- (void)doRandomChanged:(id)sender {
    BOOL on = self.doRandomCheck.state == NSControlStateValueOn;
    self.randomMinField.enabled = on;
    self.randomMaxField.enabled = on;
    self.lengthField.enabled = !on;
}

- (void)resetSymbols:(id)sender {
    self.symbolsField.stringValue = @"!@#$%^&*()_+-=[]{};':,.<>?";
}

- (void)guidFormatChanged:(id)sender {
    NSDictionary *info = @{
        @"N" : @"32 digits:\n\nExample: 00000000000000000000000000000000",
        @"D" : @"32 digits separated by hyphens:\n\nExample: 00000000-0000-0000-0000-000000000000",
        @"B" : @"32 digits separated by hyphens, enclosed in braces:\n\nExample: {00000000-0000-0000-0000-000000000000}",
        @"P" : @"32 digits separated by hyphens, enclosed in parentheses:\n\nExample: (00000000-0000-0000-0000-000000000000)",
        @"X" : @"Four hexadecimal values enclosed in braces, where the fourth value is a subset of eight hexadecimal values that is also enclosed in braces:\n\nExample: {0x00000000,0x0000,0x0000,{0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}}",
    };
    self.guidInfoLabel.stringValue = info[self.guidFormatPopup.titleOfSelectedItem] ?: @"";
}

- (void)outputModeChanged:(id)sender {
    BOOL inlineMode = self.radioInline.state == NSControlStateValueOn;
    BOOL replaceMode = self.radioReplace.state == NSControlStateValueOn;
    BOOL perLine = inlineMode || replaceMode;
    if (perLine) {
        long lineCount = (long)sci(SCI_GETLINECOUNT);
        self.quantityField.stringValue = @(lineCount).stringValue;
        self.guidQuantityField.stringValue = @(lineCount).stringValue;
    }
    self.quantityField.enabled = !perLine;
    self.guidQuantityField.enabled = !perLine;
    self.separatorField.enabled = inlineMode;
    self.replaceField.enabled = replaceMode;
    if (replaceMode) [self updateOccurrences];
}

- (void)updateOccurrences {
    std::string text = sciAllText();
    std::string token = self.replaceField.stringValue.UTF8String ?: "";
    long count = 0;
    if (!token.empty()) {
        size_t pos = 0;
        while ((pos = text.find(token, pos)) != std::string::npos) {
            count++;
            pos += token.size();
        }
    }
    self.occurrencesLabel.stringValue =
        [NSString stringWithFormat:@"%ld occurrences", count];
}

- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object == self.replaceField &&
        self.radioReplace.state == NSControlStateValueOn)
        [self updateOccurrences];
    if (note.object == self.quantityField) {
        self.quantityField.textColor =
            clampInt(self.quantityField, 0, INT32_MAX) > 1024000
                ? NSColor.systemRedColor
                : NSColor.labelColor;
    }
}

- (void)reloadSettings:(id)sender {
    _settings.load(sIniPath, /*reset=*/true);
    [self loadControlsFromSettings];
    [self outputModeChanged:nil];
    [self doRandomChanged:nil];
    [self guidFormatChanged:nil];
}

// ── generation ──────────────────────────────────────────────────────────────

- (void)showMessage:(NSString *)msg {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"nppRandomStringGenerator";
    a.informativeText = msg;
    [a runModal];
}

- (void)generateClicked:(id)sender {
    bool guidTab = [self.tabs indexOfTabViewItem:self.tabs.selectedTabViewItem] == 1;
    bool replaceMode = self.radioReplace.state == NSControlStateValueOn;
    if (replaceMode && self.replaceField.stringValue.length == 0) {
        [self showMessage:@"Please enter a placeholder to replace."];
        [self.window makeFirstResponder:self.replaceField];
        return;
    }
    // Min/max validation (upstream blocked focus-leave; we block Generate).
    int rmin = clampInt(self.randomMinField, 2, 255);
    int rmax = clampInt(self.randomMaxField, 3, 256);
    if (self.doRandomCheck.state == NSControlStateValueOn && rmin >= rmax) {
        [self showMessage:@"Minimum length must be smaller than maximum length."];
        return;
    }

    rsg::CharsetOptions co;
    co.numbers = self.numbersCheck.state == NSControlStateValueOn;
    co.lowercase = self.lowercaseCheck.state == NSControlStateValueOn;
    co.uppercase = self.uppercaseCheck.state == NSControlStateValueOn;
    co.symbols = self.symbolsCheck.state == NSControlStateValueOn;
    co.symbolSet = self.symbolsField.stringValue.UTF8String ?: "";
    co.noSimilar = self.similarCheck.state == NSControlStateValueOn;
    co.beginWithLetter = self.beginLetterCheck.state == NSControlStateValueOn;
    co.inlineMode = self.radioInline.state == NSControlStateValueOn;
    co.separator = self.separatorField.stringValue.UTF8String ?: "";

    rsg::GenerateOptions go;
    go.charset = rsg::buildCharset(co);
    if (go.charset.available.empty() && !guidTab) {
        [self showMessage:@"Nothing to generate."];
        return;
    }
    go.useStartCharacters = co.beginWithLetter;
    go.noSequential = self.sequentialCheck.state == NSControlStateValueOn;
    go.noDuplicate = self.duplicateCheck.state == NSControlStateValueOn;
    go.stringLength = clampInt(self.lengthField, 2, 256);
    go.randomLength = self.doRandomCheck.state == NSControlStateValueOn;
    go.randomMin = rmin;
    go.randomMax = rmax;
    go.prefix = self.prefixField.stringValue.UTF8String ?: "";
    go.suffix = self.suffixField.stringValue.UTF8String ?: "";
    go.quantity = clampInt(self.quantityField, 1, 4096000);
    go.guids = guidTab;
    go.guidFormat = self.guidFormatPopup.titleOfSelectedItem.UTF8String ?: "D";
    go.guidQuantity = clampInt(self.guidQuantityField, 1, 4096000);
    int ncpu = (int)[[NSProcessInfo processInfo] activeProcessorCount];
    go.cores = clampInt(self.coresField, 1, ncpu);
    go.separator = co.separator;
    go.replaceToken = self.replaceField.stringValue.UTF8String ?: "";
    if (self.radioReplace.state == NSControlStateValueOn) go.mode = rsg::OutputMode::Replace;
    else if (self.radioInline.state == NSControlStateValueOn) go.mode = rsg::OutputMode::Inline;
    else if (self.radioCurrent.state == NSControlStateValueOn) go.mode = rsg::OutputMode::CurrentDocument;
    else go.mode = rsg::OutputMode::NewDocument;

    // Snapshot the document on the MAIN thread for the per-line modes.
    auto inputLines = std::make_shared<std::vector<std::string>>();
    bool perLine = go.mode == rsg::OutputMode::Inline || go.mode == rsg::OutputMode::Replace;
    std::string eol = docEol();
    if (perLine) *inputLines = rsg::splitLines(sciAllText());
    if (go.mode == rsg::OutputMode::NewDocument)
        nppMsg(NPPM_MENUCOMMAND, 0, 41001);  // IDM_FILE_NEW (async; done well before insert)
    if (go.mode == rsg::OutputMode::CurrentDocument) sci(SCI_DOCUMENTEND);

    self.generateButton.enabled = NO;
    self.cancelButton.enabled = YES;
    [self.spinner startAnimation:nil];
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _cancelFlag = cancel;

    auto opts = std::make_shared<rsg::GenerateOptions>(go);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        rsg::GenerateResult r = rsg::generate(*opts, *inputLines, *cancel);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishGeneration:r perLine:perLine eol:eol];
        });
    });
}

- (void)finishGeneration:(const rsg::GenerateResult &)r
                 perLine:(bool)perLine
                     eol:(const std::string &)eol {
    if (!r.cancelled) {
        sci(SCI_BEGINUNDOACTION);
        if (perLine) {
            std::string text;
            for (size_t i = 0; i < r.lines.size(); i++) {
                if (i) text += eol;
                text += r.lines[i];
            }
            sci(SCI_SETTEXT, 0, (intptr_t)text.c_str());
        } else {
            // '\n' blocks → the document's EOL.
            std::string text = r.text;
            if (eol != "\n") {
                std::string mapped;
                mapped.reserve(text.size() + text.size() / 16);
                for (char c : text) {
                    if (c == '\n') mapped += eol;
                    else mapped.push_back(c);
                }
                text = std::move(mapped);
            }
            sci(SCI_ADDTEXT, text.size(), (intptr_t)text.data());
        }
        sci(SCI_ENDUNDOACTION);
    }

    [self.spinner stopAnimation:nil];
    self.cancelButton.enabled = NO;
    self.generateButton.enabled = YES;

    if (self.closeNoMessageCheck.state != NSControlStateValueOn) {
        NSString *msg = r.cancelled
            ? [NSString stringWithFormat:@"The generation was cancelled after %.3f seconds.", r.seconds]
            : [NSString stringWithFormat:@"Strings are generated in %.3f seconds.", r.seconds];
        [self showMessage:msg];
    }
    if (self.saveOnCloseCheck.state == NSControlStateValueOn)
        [self saveControlsToSettings];
    [self.window close];
}

- (void)cancelClicked:(id)sender {
    if (_cancelFlag) _cancelFlag->store(true);
}

- (void)windowWillClose:(NSNotification *)note {
    if (_cancelFlag) _cancelFlag->store(true);
    dispatch_async(dispatch_get_main_queue(), ^{ sGenerate = nil; });
}

@end

void rsgShowConfigAndGenerate(const NppData &npp, const std::string &iniPath) {
    gNpp = npp;
    sIniPath = iniPath;
    if (sGenerate) {
        [sGenerate.window makeKeyAndOrderFront:nil];
        return;
    }
    sGenerate = [[RsgGenerateController alloc] init];
    [sGenerate.window makeKeyAndOrderFront:nil];
}

// ── Insert GUID ─────────────────────────────────────────────────────────────

@interface RsgInsertGuidController : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSArray<NSButton *> *radios;
@end

static RsgInsertGuidController *sInsertGuid = nil;

@implementation RsgInsertGuidController {
    rsg::Settings _settings;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _settings.load(sIniPath);

    NSWindow *w = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 520, 262)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    w.title = @"Insert Guid";
    w.releasedWhenClosed = NO;
    w.delegate = self;
    self.window = w;
    NSView *root = w.contentView;

    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(12, 56, 496, 194)];
    box.title = @"Format";
    [root addSubview:box];
    NSView *bv = box.contentView;

    struct Item { NSString *name, *title; };
    NSArray *titles = @[
        @[ @"radioN", @"N: 00000000000000000000000000000000" ],
        @[ @"radioD", @"D: 00000000-0000-0000-0000-000000000000" ],
        @[ @"radioB", @"B: {00000000-0000-0000-0000-000000000000}" ],
        @[ @"radioP", @"P: (00000000-0000-0000-0000-000000000000)" ],
        @[ @"radioX", @"X: {0x00000000,0x0000,0x0000,{0x00,0x00,…,0x00}}" ],
        @[ @"radioUE", @"UE: (ID=00000000000000000000000000000000)" ],
    ];
    NSMutableArray<NSButton *> *radios = [NSMutableArray array];
    CGFloat ry = 140;
    for (NSArray *pair in titles) {
        NSButton *r = mkRadio(bv, NSMakeRect(10, ry, 470, 20), pair[1], self,
                              @selector(radioPicked:));
        r.identifier = pair[0];
        [radios addObject:r];
        ry -= 25;
    }
    self.radios = radios;

    std::string quick = _settings.get("QuickGuidFormat", "radioD");
    NSString *quickName = [NSString stringWithUTF8String:quick.c_str()] ?: @"radioD";
    BOOL any = NO;
    for (NSButton *r in radios)
        if ([r.identifier isEqualToString:quickName]) { r.state = NSControlStateValueOn; any = YES; }
    if (!any) radios[1].state = NSControlStateValueOn;

    mkButton(root, NSMakeRect(304, 12, 100, 32), @"OK", self, @selector(okClicked:));
    mkButton(root, NSMakeRect(408, 12, 100, 32), @"Cancel", self, @selector(cancelClicked:));
    [w center];
    return self;
}

- (void)radioPicked:(id)sender {}

- (void)okClicked:(id)sender {
    static NSDictionary<NSString *, NSString *> *formats = @{
        @"radioN" : @"N", @"radioD" : @"D", @"radioB" : @"B",
        @"radioP" : @"P", @"radioX" : @"X", @"radioUE" : @"UE",
    };
    for (NSButton *r in self.radios) {
        if (r.state != NSControlStateValueOn) continue;
        std::string g = rsg::randomGuid(formats[r.identifier].UTF8String,
                                        rsg::defaultRandom());
        sci(SCI_INSERTTEXT, (uintptr_t)sci(SCI_GETCURRENTPOS), (intptr_t)g.c_str());
        _settings.set("QuickGuidFormat", r.identifier.UTF8String ?: "radioD");
        _settings.save();
        break;
    }
    [self.window close];
}

- (void)cancelClicked:(id)sender { [self.window close]; }

- (void)windowWillClose:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{ sInsertGuid = nil; });
}

@end

void rsgShowInsertGuid(const NppData &npp, const std::string &iniPath) {
    gNpp = npp;
    sIniPath = iniPath;
    if (sInsertGuid) {
        [sInsertGuid.window makeKeyAndOrderFront:nil];
        return;
    }
    sInsertGuid = [[RsgInsertGuidController alloc] init];
    [sInsertGuid.window makeKeyAndOrderFront:nil];
}

// ── About ───────────────────────────────────────────────────────────────────

void rsgShowAbout(void) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"nppRandomStringGenerator";
    a.informativeText =
        @"Version 1.0.0\n\n"
        @"Generate any number of random passwords/strings or GUIDs into a new "
        @"document, the current document, appended to each line, or replacing "
        @"a placeholder.\n\n"
        @"Original Windows plugin by Maurice (CMBSolutions), MIT license\n"
        @"github.com/cmbsolutions/nppRandomStringGenerator\n\n"
        @"macOS port for Nextpad++.";
    [a addButtonWithTitle:@"OK"];
    [a addButtonWithTitle:@"Open project page"];
    if ([a runModal] == NSAlertSecondButtonReturn) {
        [[NSWorkspace sharedWorkspace]
            openURL:[NSURL URLWithString:@"https://github.com/cmbsolutions/"
                                         @"nppRandomStringGenerator"]];
    }
}

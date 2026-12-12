#import "VaramozhiController.h"

#import <Carbon/Carbon.h>
#include <memory>
#include <string>

#include "embedded_rules.h"
#include "macos_ime_logic.h"

namespace {

NSString *NSStringFromU16(const std::u16string& s) {
  if (s.empty()) return @"";
  return [NSString stringWithCharacters:reinterpret_cast<const unichar *>(s.data())
                                 length:s.size()];
}

static BOOL gMalayalamEnabled = YES;

}  // namespace

@implementation VaramozhiInputController {
  std::unique_ptr<varamozhi::macos::MacosImeLogic> _logic;
}

- (instancetype)initWithServer:(IMKServer *)server delegate:(id)delegate client:(id)inputClient {
  self = [super initWithServer:server delegate:delegate client:inputClient];
  if (self) {
    _logic = std::make_unique<varamozhi::macos::MacosImeLogic>(varamozhi::GetEmbeddedRuleSet());
    _logic->SetMalayalamEnabled(gMalayalamEnabled);
  }
  return self;
}

- (void)syncMode {
  if (!_logic) return;
  _logic->SetMalayalamEnabled(gMalayalamEnabled);
}

- (NSUInteger)recognizedEvents:(id)sender {
  (void)sender;
  return NSEventMaskKeyDown;
}

- (void)activateServer:(id)sender {
  [super activateServer:sender];
  [self syncMode];
}

- (void)deactivateServer:(id)sender {
  [self commitComposition:sender];
  [super deactivateServer:sender];
}

- (void)commitComposition:(id)sender {
  if (!_logic || !_logic->HasMarkedText()) return;
  std::u16string text = _logic->FlushComposition();
  id client = sender ?: [self client];
  if (client && !text.empty()) {
    [client insertText:NSStringFromU16(text)
        replacementRange:NSMakeRange(NSNotFound, 0)];
  }
}

- (void)applyAction:(const varamozhi::macos::KeyAction&)act client:(id)client {
  if (!client) return;
  if (act.has_commit && !act.commit_text.empty()) {
    [client insertText:NSStringFromU16(act.commit_text)
        replacementRange:NSMakeRange(NSNotFound, 0)];
  }
  if (act.update_marked) {
    NSRange repl = NSMakeRange(NSNotFound, 0);
    if (act.replace_before_units > 0 && [client respondsToSelector:@selector(selectedRange)]) {
      NSRange sel = [client selectedRange];
      if (sel.location != NSNotFound && sel.length == 0 &&
          sel.location >= act.replace_before_units) {
        repl = NSMakeRange(sel.location - act.replace_before_units, act.replace_before_units);
      }
    }
    NSString *marked = NSStringFromU16(act.marked_text);
    if (marked.length == 0) {
      [client setMarkedText:@""
             selectionRange:NSMakeRange(0, 0)
           replacementRange:repl];
    } else {
      NSDictionary *attrs = @{
        NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle),
        NSMarkedClauseSegmentAttributeName : @(0),
      };
      NSAttributedString *attrMarked =
          [[NSAttributedString alloc] initWithString:marked attributes:attrs];
      [client setMarkedText:attrMarked
             selectionRange:NSMakeRange(marked.length, 0)
           replacementRange:repl];
    }
  }
}

- (BOOL)handleEvent:(NSEvent *)event client:(id)sender {
  if (event.type != NSEventTypeKeyDown) return NO;
  [self syncMode];

  NSEventModifierFlags mods =
      event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                             NSEventModifierFlagOption);
  unsigned short keyCode = event.keyCode;

  // Ctrl+Space or F12 toggles between Malayalam and English (matches Windows IME).
  if ((mods == NSEventModifierFlagControl && keyCode == kVK_Space) ||
      (mods == 0 && keyCode == kVK_F12)) {
    [self commitComposition:sender];
    gMalayalamEnabled = !gMalayalamEnabled;
    _logic->SetMalayalamEnabled(gMalayalamEnabled);
    return YES;
  }

  // Pass through any Cmd/Ctrl/Option shortcut after committing active composition.
  if (mods != 0) {
    [self commitComposition:sender];
    return NO;
  }

  if (!gMalayalamEnabled) {
    return NO;
  }

  // Backspace deletes inside active composition word before passing through to the host.
  if (keyCode == kVK_Delete) {
    auto act = _logic->HandleBackspace();
    if (!act.handled) return NO;
    [self applyAction:act client:sender];
    return YES;
  }

  // Navigation / Enter / Tab / Escape commit active word and let the host process the key.
  if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter || keyCode == kVK_Tab ||
      keyCode == kVK_Escape || keyCode == kVK_LeftArrow || keyCode == kVK_RightArrow ||
      keyCode == kVK_UpArrow || keyCode == kVK_DownArrow || keyCode == kVK_Home ||
      keyCode == kVK_End || keyCode == kVK_PageUp || keyCode == kVK_PageDown ||
      keyCode == kVK_ForwardDelete) {
    [self commitComposition:sender];
    return NO;
  }

  NSString *chars = event.characters;
  if (chars.length != 1) {
    [self commitComposition:sender];
    return NO;
  }
  unichar ch = [chars characterAtIndex:0];
  if (ch < 0x20 || ch > 0x7E) {
    [self commitComposition:sender];
    return NO;
  }

  std::u16string beforeCtx;
  if (!_logic->HasMarkedText() && sender &&
      [sender respondsToSelector:@selector(selectedRange)] &&
      [sender respondsToSelector:@selector(attributedSubstringForProposedRange:actualRange:)]) {
    NSRange sel = [sender selectedRange];
    if (sel.location != NSNotFound && sel.length == 0 && sel.location > 0) {
      NSUInteger grab = MIN((NSUInteger)8, sel.location);
      NSAttributedString *sub =
          [sender attributedSubstringForProposedRange:NSMakeRange(sel.location - grab, grab)
                                          actualRange:NULL];
      if (sub.string.length > 0) {
        NSString *s = sub.string;
        beforeCtx.resize(s.length);
        [s getCharacters:reinterpret_cast<unichar *>(&beforeCtx[0])
                   range:NSMakeRange(0, s.length)];
      }
    }
  }

  auto act = _logic->HandlePrintableAscii(static_cast<char16_t>(ch), beforeCtx);
  if (!act.handled) return NO;
  [self applyAction:act client:sender];
  return YES;
}

- (NSMenu *)menu {
  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Varamozhi Keyboard"];

  NSMenuItem *toggleItem = [[NSMenuItem alloc] initWithTitle:@"Malayalam typing (Ctrl+Space)"
                                                      action:@selector(toggleMalayalamMode:)
                                               keyEquivalent:@""];
  toggleItem.target = self;
  toggleItem.state = gMalayalamEnabled ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:toggleItem];

  NSMenuItem *guideItem = [[NSMenuItem alloc] initWithTitle:@"Typing guide"
                                                     action:@selector(openTypingGuide:)
                                              keyEquivalent:@""];
  guideItem.target = self;
  [menu addItem:guideItem];

  NSMenuItem *updateItem = [[NSMenuItem alloc] initWithTitle:@"Check for updates…"
                                                      action:@selector(openUpdateCheck:)
                                               keyEquivalent:@""];
  updateItem.target = self;
  [menu addItem:updateItem];

  [menu addItem:[NSMenuItem separatorItem]];

  auto rs = varamozhi::GetEmbeddedRuleSet();
  NSString *statusTitle =
      [NSString stringWithFormat:@"Varamozhi Keyboard 1.0.2 • %zu built-in rules",
                                 rs ? rs->stats.sheet_rules : static_cast<size_t>(0)];
  NSMenuItem *statusItem = [[NSMenuItem alloc] initWithTitle:statusTitle
                                                      action:nil
                                               keyEquivalent:@""];
  statusItem.enabled = NO;
  [menu addItem:statusItem];

  return menu;
}

- (void)toggleMalayalamMode:(id)sender {
  (void)sender;
  [self commitComposition:[self client]];
  gMalayalamEnabled = !gMalayalamEnabled;
  if (_logic) _logic->SetMalayalamEnabled(gMalayalamEnabled);
}

- (void)openTypingGuide:(id)sender {
  (void)sender;
  NSString *bundled = [[NSBundle mainBundle] pathForResource:@"varamozhi"
                                                      ofType:@"html"
                                                 inDirectory:@"help"];
  if (bundled && [[NSFileManager defaultManager] fileExistsAtPath:bundled]) {
    NSURLComponents *comps = [[NSURLComponents alloc] initWithURL:[NSURL fileURLWithPath:bundled]
                                          resolvingAgainstBaseURL:NO];
    comps.fragment = @"guide";
    if (comps.URL) {
      [[NSWorkspace sharedWorkspace] openURL:comps.URL];
      return;
    }
  }
  [[NSWorkspace sharedWorkspace]
      openURL:[NSURL URLWithString:@"https://cibu.github.io/varamozhi/#guide"]];
}

- (void)openUpdateCheck:(id)sender {
  (void)sender;
  NSString *ver =
      [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0.2";
  NSString *urlStr =
      [NSString stringWithFormat:@"https://cibu.github.io/varamozhi/update.html?p=macos&v=%@", ver];
  NSURL *url = [NSURL URLWithString:urlStr];
  if (url) {
    [[NSWorkspace sharedWorkspace] openURL:url];
  }
}

@end

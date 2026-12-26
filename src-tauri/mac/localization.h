#pragma once
#import <Foundation/Foundation.h>

// Chinese literals also serve as the fallback for unbundled tools and tests.
#define FQL(key) [NSBundle.mainBundle localizedStringForKey:(key) value:(key) table:nil]

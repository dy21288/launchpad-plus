// 调 SwiftUI 里苹果自己用的玻璃配方（Siri AI 的「应用程序」面板、输入条就是这么写的：
// _Glass.siri.subvariant("searchResults" / "spotlightField").adaptive(false).excludingShadow(true)）。
// 这些函数系统里有、但不对外公开，Swift 里写不出来，所以在这里按 Swift 的调用方式直接调；
// 都是运行时按名字找，以后系统改了名字找不到就返回 false，Swift 那边改用普通系统玻璃
#include "SiriGlass.h"
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SWIFTCC __attribute__((swiftcall))
#define OUT __attribute__((swift_indirect_result))
#define SELF __attribute__((swift_context))
typedef SWIFTCC void (*GetterFn)(OUT void *out);
typedef SWIFTCC void (*StringFn)(OUT void *out, uint64_t w0, uint64_t w1, SELF const void *self);
typedef SWIFTCC void (*BoolFn)(OUT void *out, bool b, SELF const void *self);
typedef SWIFTCC void (*ExplicitFn)(OUT void *out, void *owned);

/// 15 个字以内的英文字符串按 Swift 的「小字符串」写法放进两个字
static bool small_string(const char *s, uint64_t *w0, uint64_t *w1) {
    size_t n = strlen(s);
    if (n > 15) return false;
    uint8_t b[16] = {0};
    for (size_t i = 0; i < n; i++) {
        if ((uint8_t)s[i] >= 0x80) return false;
        b[i] = (uint8_t)s[i];
    }
    b[15] = 0xE0 | (uint8_t)n;
    memcpy(w0, b, 8);
    memcpy(w1, b + 8, 8);
    return true;
}

bool lp_make_glass(void *out, const char *kind, const char *subvariant) {
    char name[96];
    snprintf(name, sizeof name, "$s7SwiftUI6_GlassV%zu%sACvgZ", strlen(kind), kind);   // static var <kind>: _Glass
    GetterFn get = (GetterFn)dlsym(RTLD_DEFAULT, name);
    StringFn sub = (StringFn)dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassV10subvariantyACSSSgF");
    BoolFn adaptive = (BoolFn)dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassV8adaptiveyACSbF");
    BoolFn noShadow = (BoolFn)dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassV15excludingShadowyACSbF");
    ExplicitFn make = (ExplicitFn)dlsym(RTLD_DEFAULT, "$s7SwiftUI5GlassV8explicitAcA01_C0V_tcfC");   // Glass(explicit:)
    const uint8_t *meta = (const uint8_t *)dlsym(RTLD_DEFAULT, "$s7SwiftUI6_GlassVN");
    uint64_t w0, w1;
    if (!get || !sub || !adaptive || !noShadow || !make || !meta || !small_string(subvariant, &w0, &w1)) return false;
    // _Glass 有多大：类型信息前面那个指针指着的表里第 64 字节（指针高位的签名去掉）
    const uint8_t *vwt = (const uint8_t *)((uintptr_t)(*(const void *const *)(meta - 8)) & 0x00007fffffffffffULL);
    size_t size = *(const size_t *)(vwt + 64);
    if (size == 0 || size > 4096) return false;
    void *a = calloc(1, size + 64), *b = calloc(1, size + 64), *c = calloc(1, size + 64), *d = calloc(1, size + 64);
    if (!a || !b || !c || !d) { free(a); free(b); free(c); free(d); return false; }
    get(a);
    sub(b, w0, w1, a);
    adaptive(c, false, b);
    noShadow(d, true, c);
    make(out, d);   // d 交给 Glass 了；a、b、c 里的几个小东西只在启动时做一次，不回收
    free(a); free(b); free(c); free(d);
    return true;
}

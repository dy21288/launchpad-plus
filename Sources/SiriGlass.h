// 给 Swift 用的：拿 Siri AI 自己用的系统玻璃配方（实现在 SiriGlass.c）
#include <stdbool.h>

/// 做一份 SwiftUI 的 Glass 放进 out：_Glass.<kind>.subvariant(subvariant).adaptive(false).excludingShadow(true)，
/// 再用 Glass(explicit:) 转成普通 Glass。系统里找不到这套配方时返回 false，out 不动
bool lp_make_glass(void *out, const char *kind, const char *subvariant);

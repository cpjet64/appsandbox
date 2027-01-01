#pragma once

/* MSBuild supplies the same major.minor.patch used in Windows release names. */
#ifndef ASB_VERSION_SHORT
#define ASB_VERSION_SHORT 0.0.0
#endif
#define ASB_VER_STR2(x) #x
#define ASB_VER_STR(x) ASB_VER_STR2(x)
#define ASB_PRODUCT_VER ASB_VER_STR(ASB_VERSION_SHORT)

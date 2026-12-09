// A Vulkan layer that makes one call fail (tests/blitz/gpu/run.sh, GP1): the GPU failures that
// lavapipe alone cannot give. FAIL=WHAT[:N] fails the calls of WHAT after the first N (0), so
// N = 1 spares the first window. WHAT: device (the calls after the first N), swapchain (those
// of the surfaces made after the first N), resize (each surface's swapchains after its first N + 1:
// the configure of a resize, GR1), or present: no GPU can present to the surfaces made after
// the first N.
// Declares the few Vulkan and loader types it uses, so no Vulkan headers are needed.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef void (*Fn)(void);
typedef int32_t Result;
typedef Fn (*GetProc)(void *, const char *);
typedef struct Base { int32_t type; const struct Base *next; } Base;
// VkLayerInstanceLink and VkLayerDeviceLink have this layout (the device's second function is
// vkGetDeviceProcAddr), VkLayerInstanceCreateInfo and VkLayerDeviceCreateInfo the one below.
typedef struct Link { struct Link *next; GetProc gipa; GetProc second; } Link;
typedef struct { int32_t type; const void *next; int32_t function; union { Link *link; } u; } Chain;
typedef struct { int32_t type; void *next; uint32_t version; GetProc gipa, gdpa, gpdpa; } Negotiate;

enum { LOADER_INSTANCE = 47, LOADER_DEVICE = 48, LINK_INFO = 0 };
enum { INITIALIZATION_FAILED = -3, SURFACE_LOST = -1000000000 };

static GetProc next_gipa, next_gdpa;
static void *instance;
static uint64_t surfaces[16];
static int swapchains[16];
static int made;

// The N of FAIL=what:N, or -1 when FAIL does not name `what`.
static int spared(const char *what) {
	const char *f = getenv("FAIL");
	size_t n = strlen(what);
	if (!f || strncmp(f, what, n) || (f[n] && f[n] != ':')) return -1;
	return f[n] ? atoi(f + n + 1) : 0;
}

// Whether this call of `what` fails.
static int fails(const char *what) {
	static int calls;
	int n = spared(what);
	return n >= 0 && __atomic_fetch_add(&calls, 1, __ATOMIC_RELAXED) >= n;
}

// The loader's link for the next layer, taken from the create info.
static Link *take_link(const void *info, int32_t type) {
	for (const Base *b = ((const Base *)info)->next; b; b = b->next) {
		Chain *c = (Chain *)b;
		if (c->type == type && c->function == LINK_INFO) {
			Link *l = c->u.link;
			c->u.link = l->next;
			return l;
		}
	}
	return NULL;
}

static Result create_instance(const void *info, const void *alloc, void **out) {
	Link *l = take_link(info, LOADER_INSTANCE);
	if (!l) return INITIALIZATION_FAILED;
	next_gipa = l->gipa;
	Result r = ((Result (*)(const void *, const void *, void **))next_gipa(NULL, "vkCreateInstance"))(info, alloc, out);
	if (!r) instance = *out;
	return r;
}

static Result create_device(void *gpu, const void *info, const void *alloc, void **out) {
	if (fails("device")) return INITIALIZATION_FAILED;
	Link *l = take_link(info, LOADER_DEVICE);
	if (!l) return INITIALIZATION_FAILED;
	next_gdpa = l->second;
	return ((Result (*)(void *, const void *, const void *, void **))l->gipa(instance, "vkCreateDevice"))(gpu, info, alloc, out);
}

static Result create_surface(const char *name, void *in, const void *info, const void *alloc, uint64_t *out) {
	Result r = ((Result (*)(void *, const void *, const void *, uint64_t *))next_gipa(in, name))(in, info, alloc, out);
	if (!r && made < 16) surfaces[made++] = *out;
	return r;
}
static Result create_xlib_surface(void *in, const void *info, const void *alloc, uint64_t *out) { return create_surface("vkCreateXlibSurfaceKHR", in, info, alloc, out); }
static Result create_xcb_surface(void *in, const void *info, const void *alloc, uint64_t *out) { return create_surface("vkCreateXcbSurfaceKHR", in, info, alloc, out); }
static Result create_wayland_surface(void *in, const void *info, const void *alloc, uint64_t *out) { return create_surface("vkCreateWaylandSurfaceKHR", in, info, alloc, out); }

static Result surface_support(void *gpu, uint32_t family, uint64_t surface, uint32_t *out) {
	int n = spared("present");
	for (int i = 0; n >= 0 && i < made; i++)
		if (surfaces[i] == surface && i >= n) {
			*out = 0;
			return 0;
		}
	return ((Result (*)(void *, uint32_t, uint64_t, uint32_t *))next_gipa(instance, "vkGetPhysicalDeviceSurfaceSupportKHR"))(gpu, family, surface, out);
}

// The swapchains of the surfaces made after the first N fail, however often a surface makes one:
// on Wayland a window's first configure makes its swapchain again (WL1), so a count of the
// calls would fail the first window's second one, not a later window's.
static Result create_swapchain(void *dev, const void *info, const void *alloc, uint64_t *out) {
	int n = spared("swapchain");
	// VkSwapchainCreateInfoKHR: sType, pNext, flags, then the surface (a 64-bit handle).
	uint64_t surface = *(const uint64_t *)((const char *)info + 24);
	for (int i = 0; n >= 0 && i < made; i++)
		if (surfaces[i] == surface && i >= n) return SURFACE_LOST;
	int r = spared("resize");
	for (int i = 0; r >= 0 && i < made; i++)
		if (surfaces[i] == surface && __atomic_fetch_add(&swapchains[i], 1, __ATOMIC_RELAXED) > r) return SURFACE_LOST;
	return ((Result (*)(void *, const void *, const void *, uint64_t *))next_gdpa(dev, "vkCreateSwapchainKHR"))(dev, info, alloc, out);
}

static Fn gdpa(void *dev, const char *name) {
	if (!strcmp(name, "vkGetDeviceProcAddr")) return (Fn)gdpa;
	Fn real = next_gdpa(dev, name);
	return real && !strcmp(name, "vkCreateSwapchainKHR") ? (Fn)create_swapchain : real;
}

static Fn gipa(void *in, const char *name) {
	if (!strcmp(name, "vkGetInstanceProcAddr")) return (Fn)gipa;
	if (!strcmp(name, "vkCreateInstance")) return (Fn)create_instance;
	if (!strcmp(name, "vkGetDeviceProcAddr")) return (Fn)gdpa;
	if (!strcmp(name, "vkCreateDevice")) return (Fn)create_device;
	if (!in) return NULL;
	Fn real = next_gipa(in, name);
	if (real && !strcmp(name, "vkCreateXlibSurfaceKHR")) return (Fn)create_xlib_surface;
	if (real && !strcmp(name, "vkCreateXcbSurfaceKHR")) return (Fn)create_xcb_surface;
	if (real && !strcmp(name, "vkCreateWaylandSurfaceKHR")) return (Fn)create_wayland_surface;
	if (real && !strcmp(name, "vkGetPhysicalDeviceSurfaceSupportKHR")) return (Fn)surface_support;
	if (real && !strcmp(name, "vkCreateSwapchainKHR")) return (Fn)create_swapchain;
	return real;
}

__attribute__((visibility("default"))) Result vkNegotiateLoaderLayerInterfaceVersion(Negotiate *n) {
	if (n->version > 2) n->version = 2;
	n->gipa = gipa;
	n->gdpa = gdpa;
	n->gpdpa = NULL;
	return 0;
}

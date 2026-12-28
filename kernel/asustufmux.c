// SPDX-License-Identifier: MIT
/*
 * asustufmux - experimental ASUS TUF adaptation of predator-mux's nvmuxk.
 *
 * Issues NVIDIA RM display-mux controls at RS_PRIV_LEVEL_KERNEL through the
 * open kernel modules' exported nvidia_get_rm_ops().  The RM sequence
 * (INIT_MUX_DATA / RUN_PRE / SWITCH / RUN_POST / GET_STATUS) is
 * KERNEL_PRIVILEGED, so no userspace process can call it at any uid.
 *
 * This file is derived from predator-mux's kernel/nvmuxk.c (MIT, Copyright (c)
 * 2026 Abduxoliq Ashuraliyev).  The RM ABI, the ACPI display-id derivation and
 * the sequence mechanics are kept as-is; what changed is ASUS-specific safety:
 *
 *   - allow_switch defaults to 0: the module then loads read-only and refuses
 *     every mutating command.  Switching must be requested explicitly with
 *     allow_switch=1.
 *   - Mutating commands additionally require ALL of:
 *       * the running NVIDIA driver version equals ASUSTUFMUX_ABI_VERSION
 *         (force=1 on a mismatch allows read-only diagnostics ONLY);
 *       * ASUS DMI (system or board vendor starts with "ASUS");
 *       * valid EDID manufacturer/product ids passed as module parameters;
 *       * NvDDS MXDS and MXDM methods verified in the dGPU's own ACPI
 *         namespace under the display child that owns the panel acpiId.
 *   - Display selection only accepts an embedded-DisplayPort display
 *     (DFP_GET_INFO flags bit 15) that answers GET_MUX_STATUS and, when
 *     QUERY_DISPLAY_IDS_WITH_MUX succeeds, is listed in muxDisplayMask.
 *   - The Acer-only "probe-pre" command and the "seq"/15s hold test command
 *     are not carried over.
 *
 * Evidence for this ASUS TUF FX507VV (see docs/indice-evidencias.md):
 *   - DSDT/NvDDS SSDT: _SB.PC00.PEG1.PEGP has _DOD {0x8000A450} and child
 *     LCD0 (_ADR 0x8000A450) with MXDS(Arg0), MXDM(Arg0), MXID(Arg0).
 *     MXDS(0) reads \_SB.GGOV(0x090C0014); MXDM(0) returns DPMF.
 *   - Open RM: nv_acpi_mux_method() scans direct ACPI children of the GPU,
 *     matches _ADR, evaluates MXDS/MXDM; GET_MUX_STATUS merges MXDS state and
 *     MXDM mode.  Linux has no in-tree live DDS handoff, so switching through
 *     this module is EXPERIMENTAL and must be validated on the target machine.
 *
 * ABI provenance, verified against open-gpu-kernel-modules tag 620.85.02
 * (structs compared with 610.57.04; files in reference/nvidia-headers/620.85.02):
 *   kernel-open/common/inc/nv-modeset-interface.h   rm_ops struct
 *   kernel-open/common/inc/nv-gpu-info.h            nv_gpu_info_t
 *   src/nvidia/arch/nvalloc/unix/include/nv-kernel-rmapi-ops.h
 *   src/common/sdk/nvidia/inc/nvos.h                NVOS54/NVOS64, op codes
 *   src/common/sdk/nvidia/inc/ctrl/ctrl0073/ctrl0073dfp.h
 *   src/common/sdk/nvidia/inc/ctrl/ctrl0073/ctrl0073system.h
 *   src/common/sdk/nvidia/inc/ctrl/ctrl0073/ctrl0073specific.h  SET_ACPI_ID_MAPPING
 *
 * Usage (write-only /proc/asustufmux, root):
 *   echo status  > /proc/asustufmux   read-only mux status (always allowed)
 *   echo dgpu    > /proc/asustufmux   full sequence to the dGPU
 *   echo igpu    > /proc/asustufmux   full sequence back to the iGPU
 *   echo sw-dgpu > /proc/asustufmux   INIT + SWITCH only (experimental)
 *   echo sw-igpu > /proc/asustufmux   INIT + SWITCH only, back to the iGPU
 * Output goes to dmesg (prefix "asustufmux:").
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/proc_fs.h>
#include <linux/uaccess.h>
#include <linux/pci.h>
#include <linux/acpi.h>
#include <linux/delay.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/dmi.h>

MODULE_LICENSE("Dual MIT/GPL");
MODULE_DESCRIPTION("ASUS TUF experimental display-mux control at kernel RM privilege");
MODULE_VERSION("0.1.0");

/* Panel EDID ids (bytes 0x08..0x0B as native u16, matching nvt_edid.c:
 * manfid = p->wIDManufName, productid = p->wIDProductCode).  INIT_MUX_DATA
 * fails without the real ids, and a failed INIT_MUX_DATA wedges GSP's mux
 * state until reboot.  Nothing is defaulted here: 0 refuses do_init().  The
 * scripts read the attached panel's EDID from the eDP connector and pass
 * these on insmod, never from the NvDDS reference-panel EDB1/EDB2 buffers. */
static uint manfid;
static uint productid;
static uint tconid;               /* NVKMS leaves this 0 */
static uint usequery = 1;         /* call QUERY_DISPLAY_IDS_WITH_MUX first */
static uint brightness;           /* NVKMS leaves iGpuBrightness at 0 */
static uint acpiid;               /* 0 = derive from the GPU ACPI namespace */
/* RUN_PRE/RUN_POST skip bits.  Defaults follow predator-mux's nvmuxk, where
 * only srskip=1 was accepted by GSP (0x56 NOT_SUPPORTED otherwise).  That was
 * measured on Acer hardware, NOT on this ASUS TUF; both remain overridable for
 * validation, and the switch script runs the full sequence by default. */
static uint srskip = 1;           /* 1 = SR_ENTER/SR_EXIT skip */
static uint blskip;               /* 1 = SKIP_BACKLIGHT_ENABLE */
/* Load on a driver whose version differs from ASUSTUFMUX_ABI_VERSION.  Off by
 * default; a mismatching load is restricted to read-only diagnostics. */
static uint force;
/* Master switch for mutating commands.  Off by default: a plain insmod loads
 * read-only.  Only an explicit allow_switch=1 permits switching. */
static uint allow_switch;
module_param(manfid, uint, 0444);
module_param(productid, uint, 0444);
module_param(tconid, uint, 0444);
module_param(usequery, uint, 0444);
module_param(brightness, uint, 0644);
module_param(acpiid, uint, 0444);
module_param(srskip, uint, 0644);
module_param(blskip, uint, 0644);
module_param(force, uint, 0444);
module_param(allow_switch, uint, 0444);

MODULE_PARM_DESC(manfid, "panel EDID manufacturer id (required for mutating commands)");
MODULE_PARM_DESC(productid, "panel EDID product id (required for mutating commands)");
MODULE_PARM_DESC(tconid, "panel TCON id passed to INIT_MUX_DATA (default 0)");
MODULE_PARM_DESC(usequery, "1 = call QUERY_DISPLAY_IDS_WITH_MUX before selecting the panel (default 1)");
MODULE_PARM_DESC(brightness, "iGpuBrightness for RUN_PRE_MUX_OPS, clamped to 0..100 (default 0)");
MODULE_PARM_DESC(acpiid, "ACPI id of the internal panel (0 = derive from the GPU ACPI namespace)");
MODULE_PARM_DESC(force, "load on an ABI-mismatched driver for READ-ONLY diagnostics only");
MODULE_PARM_DESC(allow_switch, "1 = permit mutating mux commands (default 0 = status only)");
MODULE_PARM_DESC(srskip, "RUN_PRE/RUN_POST skip bits (default 1, inherited from predator-mux)");
MODULE_PARM_DESC(blskip, "RUN_PRE/RUN_POST SKIP_BACKLIGHT_ENABLE bit (default 0)");

#define PFX "asustufmux: "

/* Driver release every RM struct below was transcribed from.  Checked against
 * the running driver at load; update only together with a re-read of the
 * open-gpu-kernel-modules headers listed at the top of this file. */
#define ASUSTUFMUX_ABI_VERSION "620.85.02"

typedef u32 NvU32; typedef s32 NvV32; typedef u32 NvHandle;
typedef u8 NvU8;  typedef u8 NvBool; typedef u64 NvP64;
#define NV_TRUE 1
#define NV_FALSE 0

typedef struct nvidia_stack_s *nvidia_modeset_stack_ptr;

typedef struct {
	NvU32 gpu_id;
	struct { NvU32 domain; NvU8 bus, slot, function; } pci_info;
	NvBool needs_numa_setup;
	NvBool is_soc_disp;
	void *os_device_ptr;
} nv_gpu_info_t;

typedef struct {
	void (*suspend)(NvU32 gpu_id);
	void (*resume)(NvU32 gpu_id);
	void (*remove)(NvU32 gpu_id);
	void (*probe)(const nv_gpu_info_t *gpu_info);
} nvidia_modeset_callbacks_t;

typedef struct {
	const char *version_string;                      /* must be preset */
	struct { NvBool allow_write_combining; } system_info;
	int   (*alloc_stack)(nvidia_modeset_stack_ptr *sp);
	void  (*free_stack)(nvidia_modeset_stack_ptr sp);
	NvU32 (*enumerate_gpus)(nv_gpu_info_t *gpu_info);
	int   (*open_gpu)(NvU32 gpu_id, nvidia_modeset_stack_ptr sp, NvBool reset_aware);
	void  (*close_gpu)(NvU32 gpu_id, nvidia_modeset_stack_ptr sp, NvBool reset_aware);
	void  (*op)(nvidia_modeset_stack_ptr sp, void *ops_cmd);
	int   (*set_callbacks)(const nvidia_modeset_callbacks_t *cb);
} nvidia_modeset_rm_ops_t;

extern u32 nvidia_get_rm_ops(nvidia_modeset_rm_ops_t *rm_ops);

/* nvos.h */
#define NV01_FREE     0x00000000
#define NV04_ALLOC    0x00000015
#define NV04_CONTROL  0x00000036

typedef struct { NvHandle hRoot, hObjectParent, hObjectNew; NvV32 hClass;
		 NvP64 pAllocParms; NvP64 pRightsRequested;
		 NvU32 paramsSize; NvU32 flags; NvV32 status; } NVOS64;
typedef struct { NvHandle hClient, hObject; NvV32 cmd; NvU32 flags;
		 NvP64 params; NvU32 paramsSize; NvV32 status; } NVOS54;
typedef struct { NvHandle hRoot, hObjectParent, hObjectOld; NvV32 status; } NVOS00;

typedef struct {
	NvU32 op;
	union { NVOS00 free; u8 _pad0[64];
		NVOS64 alloc; NVOS54 control; u8 _pad[512]; } params;
} rmapi_ops_t;

/* classes */
#define NV01_ROOT            0x00000000
#define NV01_DEVICE_0        0x00000080
#define NV20_SUBDEVICE_0     0x00002080
#define NV04_DISPLAY_COMMON  0x00000073

/* controls */
#define CMD_GET_SUPPORTED      0x730107
#define CMD_INIT_MUX_DATA      0x731158
#define CMD_SWITCH_MUX         0x731160
#define CMD_PRE_MUX_OPS        0x731161
#define CMD_POST_MUX_OPS       0x731162
#define CMD_GET_MUX_STATUS     0x731163
#define CMD_DFP_GET_INFO       0x731140
#define CMD_QUERY_IDS_WITH_MUX 0x73013d
#define CMD_SET_ACPI_ID_MAP    0x730284
#define CMD_GET_CONNECT_STATE  0x730108
#define ACPI_MAP_ENTRIES       16

/* NV0073_CTRL_SYSTEM_GET_CONNECT_STATE_FLAGS_METHOD 1:0
 *   _DEFAULT 0x0 (real detect)   _CACHED 0x1 (last known).  An uncached call
 * after a switch makes RM detect over the re-routed AUX. */
#define CONNECT_METHOD_DEFAULT 0x0

/* Flag bitfields from ctrl0073dfp.h (shift = low bit of each DRF range). */
#define MUX_F_SWITCH_TYPE_SHIFT       0
#define MUX_F_SR_SKIP_SHIFT           1
#define MUX_F_IGPU_POWER_TIMING_SHIFT 2
#define MUX_F_SKIP_BACKLIGHT_SHIFT    3

/* NV0073_CTRL_DISP_MUX_BACKLIGHT_BRIGHTNESS_MIN / _MAX */
#define MUX_BRIGHTNESS_MIN     0U
#define MUX_BRIGHTNESS_MAX   100U

/* ctrl0073dfp.h: NV0073_CTRL_DFP_FLAGS_EMBEDDED_DISPLAYPORT is bit 15,
 * NV0073_CTRL_DFP_FLAGS_DYNAMIC_MUX_CAPABLE is bit 30. */
#define DFP_FLAG_EMBEDDED_DP      (1U << 15)
#define DFP_FLAG_DYNAMIC_MUX      (1U << 30)

typedef struct { NvU32 deviceId; NvHandle hClientShare, hTargetClient, hTargetDevice;
		 NvV32 flags; u64 vaSpaceSize, vaStartInternal, vaLimitInternal;
		 NvV32 vaMode; } NV0080_ALLOC;
typedef struct { NvU32 subDeviceId; } NV2080_ALLOC;
typedef struct { NvU32 subDeviceInstance, displayMask, displayMaskDDC; } GetSupported;
typedef struct { NvU32 subDeviceInstance, displayId, muxStatus; } MuxStatus;
typedef struct { NvU32 subDeviceInstance, displayId, flags, UHBRSupportedByDfp; } DfpInfo;
typedef struct { NvU32 subDeviceInstance, muxDisplayMask; } MuxIds;
typedef struct { NvU32 subDeviceInstance, acpiId, displayId, dodIndex; } AcpiMapEnt;
typedef struct { AcpiMapEnt mapTable[ACPI_MAP_ENTRIES]; } AcpiMap;
typedef struct { NvU32 subDeviceInstance, displayId; u16 manfId, productId, tconId; } InitMuxData;
typedef struct { NvU32 subDeviceInstance, displayId, flags, iGpuBrightness,
		 preOpsLatencyMs, psrEntryLatencyMs; } PreMuxOps;
typedef struct { NvU32 subDeviceInstance, displayId, flags, auxSettleDelay,
		 muxSwitchLatencyMs; } SwitchMux;
typedef struct { NvU32 subDeviceInstance, displayId, flags, postOpsLatencyMs,
		 psrExitLatencyMs, psrExitTransitionToInactiveLatencyMs; } PostMuxOps;
typedef struct { NvU32 subDeviceInstance, flags, displayMask, retryTimeMs; } ConnectState;

static nvidia_modeset_rm_ops_t ops;
static nvidia_modeset_stack_ptr sp;
static NvU32 gpu_id;
static NvHandle hClient, hDevice, hSub, hDisp;
static bool rm_up;
static bool abi_exact;            /* running driver == ASUSTUFMUX_ABI_VERSION */
static bool dmi_asus;             /* ASUS system or board vendor */
static bool nvds_ok;              /* MXDS + MXDM found on the panel's ACPI child */

static const char *st_name(NvU32 s)
{
	switch (s & 3) {
	case 0: return "INVALID";
	case 1: return "INTEGRATED_GPU";
	case 2: return "DISCRETE_GPU";
	default: return "?";
	}
}

static const char *md_name(NvU32 s)
{
	switch ((s >> 2) & 7) {
	case 0: return "INVALID";
	case 1: return "INTEGRATED_ONLY";
	case 2: return "DISCRETE_ONLY";
	case 3: return "HYBRID";
	case 4: return "DYNAMIC(switchable)";
	default: return "?";
	}
}

static int rm_alloc(NvHandle parent, NvHandle *obj, NvV32 cls, void *p, NvU32 psz)
{
	rmapi_ops_t c;

	memset(&c, 0, sizeof c);
	c.op = NV04_ALLOC;
	c.params.alloc.hRoot = hClient;
	c.params.alloc.hObjectParent = parent;
	c.params.alloc.hObjectNew = *obj;
	c.params.alloc.hClass = cls;
	c.params.alloc.pAllocParms = (NvP64)(uintptr_t)p;
	c.params.alloc.paramsSize = psz;
	ops.op(sp, &c);
	if (c.params.alloc.status) {
		pr_err(PFX "alloc class 0x%x -> status 0x%x\n", cls, c.params.alloc.status);
		return -EIO;
	}
	*obj = c.params.alloc.hObjectNew;
	return 0;
}

static NvV32 rm_ctrl(NvHandle obj, NvV32 cmd, void *p, NvU32 psz)
{
	rmapi_ops_t c;

	memset(&c, 0, sizeof c);
	c.op = NV04_CONTROL;
	c.params.control.hClient = hClient;
	c.params.control.hObject = obj;
	c.params.control.cmd = cmd;
	c.params.control.params = (NvP64)(uintptr_t)p;
	c.params.control.paramsSize = psz;
	ops.op(sp, &c);
	return c.params.control.status;
}

static void rm_free(NvHandle obj, NvHandle parent)
{
	rmapi_ops_t c;

	memset(&c, 0, sizeof c);
	c.op = NV01_FREE;
	c.params.free.hRoot = hClient;
	c.params.free.hObjectParent = parent;
	c.params.free.hObjectOld = obj;
	ops.op(sp, &c);
}

/* ------------------------------------------------------------------------
 * Platform and ACPI verification
 * ------------------------------------------------------------------------ */

static bool asus_dmi_check(void)
{
	const char *vendor = dmi_get_system_info(DMI_SYS_VENDOR);
	const char *board = dmi_get_system_info(DMI_BOARD_VENDOR);

	if (vendor && !strncasecmp(vendor, "ASUS", 4))
		return true;
	if (board && !strncasecmp(board, "ASUS", 4))
		return true;
	return false;
}

/* ACPI display-device ids have bit 31 set (ACPI Appendix B).  Small indices
 * firmware uses for non-display children are rejected. */
#define ACPI_DISPLAY_ID_VALID 0x80000000u

static NvU32 acpi_id_from_dod(acpi_handle handle)
{
	struct acpi_buffer buf = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *pkg;
	NvU32 found = 0;
	int i;

	if (ACPI_FAILURE(acpi_evaluate_object(handle, "_DOD", NULL, &buf)))
		return 0;

	pkg = buf.pointer;
	if (pkg && pkg->type == ACPI_TYPE_PACKAGE) {
		for (i = 0; i < pkg->package.count && !found; i++) {
			union acpi_object *e = &pkg->package.elements[i];
			NvU32 id;

			if (e->type != ACPI_TYPE_INTEGER)
				continue;
			id = (NvU32)e->integer.value;
			if (id & ACPI_DISPLAY_ID_VALID)
				found = id;
		}
	}
	kfree(buf.pointer);
	return found;
}

static NvU32 acpi_id_from_children(acpi_handle handle)
{
	acpi_handle child = NULL;
	NvU32 found = 0;

	while (!found &&
	       ACPI_SUCCESS(acpi_get_next_object(ACPI_TYPE_DEVICE, handle,
						 child, &child))) {
		unsigned long long adr;

		if (ACPI_FAILURE(acpi_evaluate_integer(child, "_ADR", NULL, &adr)))
			continue;
		if ((NvU32)adr & ACPI_DISPLAY_ID_VALID)
			found = (NvU32)adr;
	}
	return found;
}

/* Return the ACPI child whose _ADR equals the panel id (and has bit 31 set). */
static acpi_handle acpi_display_child(acpi_handle handle, NvU32 wanted)
{
	acpi_handle child = NULL;

	while (ACPI_SUCCESS(acpi_get_next_object(ACPI_TYPE_DEVICE, handle,
						 child, &child))) {
		unsigned long long adr;

		if (ACPI_FAILURE(acpi_evaluate_integer(child, "_ADR", NULL, &adr)))
			continue;
		if (((NvU32)adr & ACPI_DISPLAY_ID_VALID) && (NvU32)adr == wanted)
			return child;
	}
	return NULL;
}

static bool acpi_child_has_method(acpi_handle handle, const char *name)
{
	acpi_handle tmp;

	return ACPI_SUCCESS(acpi_get_handle(handle, name, &tmp));
}

/* Derive the panel's ACPI display id from the dGPU's own namespace:
 *  1. _DOD on the GPU ACPI device (the display list firmware publishes);
 *  2. otherwise the first display child whose _ADR has bit 31 set.
 * Also verify that the matching child implements the NvDDS methods the Linux
 * RM evaluates to read mux state/mode (MXDS and MXDM); MXID is logged only. */
static NvU32 acpi_probe_panel(const nv_gpu_info_t *gpu, bool *nvds)
{
	struct pci_dev *pdev;
	acpi_handle handle, disp;
	NvU32 id;

	*nvds = false;
	pdev = pci_get_domain_bus_and_slot(gpu->pci_info.domain,
					   gpu->pci_info.bus,
					   PCI_DEVFN(gpu->pci_info.slot,
						     gpu->pci_info.function));
	if (!pdev) {
		pr_info(PFX "no pci_dev for %04x:%02x:%02x.%x\n",
			gpu->pci_info.domain, gpu->pci_info.bus,
			gpu->pci_info.slot, gpu->pci_info.function);
		return 0;
	}

	handle = ACPI_HANDLE(&pdev->dev);
	if (!handle) {
		pr_info(PFX "GPU %02x:%02x.%x has no ACPI companion\n",
			gpu->pci_info.bus, gpu->pci_info.slot,
			gpu->pci_info.function);
		pci_dev_put(pdev);
		return 0;
	}

	id = acpi_id_from_dod(handle);
	if (id)
		pr_info(PFX "acpiId 0x%08x from _DOD\n", id);
	else if ((id = acpi_id_from_children(handle)))
		pr_info(PFX "acpiId 0x%08x from a display child's _ADR\n", id);
	else
		pr_warn(PFX "no ACPI display id on this GPU\n");

	if (id) {
		disp = acpi_display_child(handle, id);
		if (disp) {
			bool mxds = acpi_child_has_method(disp, "MXDS");
			bool mxdm = acpi_child_has_method(disp, "MXDM");
			bool mxid = acpi_child_has_method(disp, "MXID");

			*nvds = mxds && mxdm;
			pr_info(PFX "NvDDS child for acpiId 0x%08x: MXDS=%d MXDM=%d MXID=%d\n",
				id, mxds, mxdm, mxid);
		} else {
			pr_warn(PFX "no ACPI child with _ADR 0x%08x under the GPU\n",
				id);
		}
	}
	pci_dev_put(pdev);
	return id;
}

/* Why mutating commands are refused right now; NULL means all gates pass. */
static const char *mutation_block_reason(void)
{
	if (!rm_up)
		return "RM objects are not ready";
	if (!allow_switch)
		return "allow_switch=0 (read-only load; pass allow_switch=1 to enable switching)";
	if (!abi_exact)
		return "NVIDIA driver ABI differs from " ASUSTUFMUX_ABI_VERSION
		       " (force=1 permits read-only diagnostics only)";
	if (!dmi_asus)
		return "DMI vendor is not ASUS";
	if (!manfid || manfid > 0xffff || !productid || productid > 0xffff)
		return "panel EDID manufacturer/product ids not supplied or out of range";
	if (tconid > 0xffff)
		return "tconid out of range";
	if (!nvds_ok)
		return "NvDDS MXDS/MXDM were not verified in the dGPU ACPI namespace";
	return NULL;
}

/* ------------------------------------------------------------------------
 * RM setup / teardown
 * ------------------------------------------------------------------------ */

static int rm_setup(void)
{
	nv_gpu_info_t *gi;
	NV0080_ALLOC da; NV2080_ALLOC sa;
	NvU32 n, pick = 0, i;
	bool selected = false;
	const char *vendor;
	int rc;

	/* nvidia_get_rm_ops() rejects a version mismatch but writes the expected
	 * string back into the struct, so a second call with it matches.  That
	 * makes the handshake version-independent, but only the handshake: every
	 * RM struct below was hand-copied from ASUSTUFMUX_ABI_VERSION's headers,
	 * so the version is checked before any control is sent. */
	ops.version_string = "";
	rc = nvidia_get_rm_ops(&ops);
	if (rc) {
		pr_info(PFX "driver reports version \"%s\", retrying\n",
			ops.version_string);
		rc = nvidia_get_rm_ops(&ops);
	}
	if (rc) {
		pr_err(PFX "nvidia_get_rm_ops failed 0x%x\n", rc);
		return -EINVAL;
	}
	pr_info(PFX "rm_ops ok, version \"%s\"\n", ops.version_string);

	abi_exact = strcmp(ops.version_string, ASUSTUFMUX_ABI_VERSION) == 0;
	if (!abi_exact) {
		if (!force) {
			pr_err(PFX "driver is %s, this module's ABI was read from %s\n",
			       ops.version_string, ASUSTUFMUX_ABI_VERSION);
			pr_err(PFX "refusing: re-check the structs against your driver, then load with force=1 for READ-ONLY diagnostics\n");
			return -EINVAL;
		}
		pr_warn(PFX "force=1 on driver %s with ABI %s: mutating commands stay blocked\n",
			ops.version_string, ASUSTUFMUX_ABI_VERSION);
	}

	dmi_asus = asus_dmi_check();
	vendor = dmi_get_system_info(DMI_SYS_VENDOR);
	pr_info(PFX "DMI vendor \"%s\" board vendor \"%s\" -> asus=%d\n",
		vendor ? vendor : "?", dmi_get_system_info(DMI_BOARD_VENDOR) ?
		dmi_get_system_info(DMI_BOARD_VENDOR) : "?", dmi_asus);

	if (ops.alloc_stack(&sp)) {
		pr_err(PFX "alloc_stack failed\n");
		return -ENOMEM;
	}

	gi = kzalloc(sizeof(*gi) * 32, GFP_KERNEL);
	if (!gi) {
		ops.free_stack(sp);
		return -ENOMEM;
	}
	n = ops.enumerate_gpus(gi);
	if (!n) {
		pr_err(PFX "no GPUs\n");
		kfree(gi);
		ops.free_stack(sp);
		return -ENODEV;
	}

	/* Prefer a GPU whose ACPI namespace actually describes a panel. */
	for (i = 0; i < n; i++) {
		bool gpu_nvds = false;
		NvU32 id = acpi_probe_panel(&gi[i], &gpu_nvds);

		if (acpiid) {
			if (id == acpiid) {
				pick = i;
				nvds_ok = gpu_nvds;
				selected = true;
				break;
			}
		} else if (id) {
			pick = i;
			acpiid = id;
			nvds_ok = gpu_nvds;
			selected = true;
			break;
		}
	}
	if (!selected && acpiid)
		pr_warn(PFX "acpiid=0x%08x override matches no GPU ACPI namespace; nvds_ok=0\n",
			acpiid);

	gpu_id = gi[pick].gpu_id;
	pr_info(PFX "gpu_id 0x%x at %04x:%02x:%02x.%x (%u GPU%s, using #%u)\n",
		gpu_id, gi[pick].pci_info.domain, gi[pick].pci_info.bus,
		gi[pick].pci_info.slot, gi[pick].pci_info.function,
		n, n == 1 ? "" : "s", pick);
	if (!acpiid)
		pr_warn(PFX "no ACPI panel id found; SET_ACPI_ID_MAPPING will be skipped and switching stays blocked\n");
	else
		pr_info(PFX "acpiId 0x%08x nvds_ok=%d\n", acpiid, nvds_ok);
	kfree(gi);

	if (ops.open_gpu(gpu_id, sp, NV_FALSE)) {
		pr_err(PFX "open_gpu failed\n");
		ops.free_stack(sp);
		return -EIO;
	}

	hClient = 0;
	if (rm_alloc(0, &hClient, NV01_ROOT, NULL, 0))
		goto err;
	pr_info(PFX "hClient 0x%08x (kernel privilege)\n", hClient);

	memset(&da, 0, sizeof da); hDevice = 0xAB000080;
	if (rm_alloc(hClient, &hDevice, NV01_DEVICE_0, &da, sizeof da))
		goto err;
	memset(&sa, 0, sizeof sa); hSub = 0xAB002080;
	if (rm_alloc(hDevice, &hSub, NV20_SUBDEVICE_0, &sa, sizeof sa))
		goto err;
	hDisp = 0xAB000073;
	if (rm_alloc(hDevice, &hDisp, NV04_DISPLAY_COMMON, NULL, 0))
		goto err;

	rm_up = true;
	pr_info(PFX "RM objects ready (disp 0x%08x)\n", hDisp);
	return 0;
err:
	ops.close_gpu(gpu_id, sp, NV_FALSE);
	ops.free_stack(sp);
	return -EIO;
}

static void rm_teardown(void)
{
	if (!rm_up)
		return;
	rm_free(hDisp, hDevice);
	rm_free(hSub, hDevice);
	rm_free(hDevice, hClient);
	rm_free(hClient, hClient);
	ops.close_gpu(gpu_id, sp, NV_FALSE);
	ops.free_stack(sp);
	rm_up = false;
}

/* ------------------------------------------------------------------------
 * Read-only display selection
 * ------------------------------------------------------------------------ */

/* Pick ONLY an embedded-DP display that answers GET_MUX_STATUS and, when
 * QUERY_DISPLAY_IDS_WITH_MUX succeeds, is present in muxDisplayMask. */
static NvU32 find_mux_display(void)
{
	GetSupported gs; MuxStatus ms; DfpInfo di; MuxIds mi;
	NvV32 st;
	NvU32 qmask = 0, chosen = 0;
	bool have_q = false;
	int b;

	memset(&mi, 0, sizeof mi);
	if (usequery) {
		st = rm_ctrl(hDisp, CMD_QUERY_IDS_WITH_MUX, &mi, sizeof mi);
		if (st) {
			pr_info(PFX "QUERY_DISPLAY_IDS_WITH_MUX status 0x%x\n", st);
		} else {
			have_q = true;
			qmask = mi.muxDisplayMask;
			pr_info(PFX "muxDisplayMask 0x%08x (authoritative)\n", qmask);
		}
	} else {
		pr_info(PFX "(skipping QUERY_DISPLAY_IDS_WITH_MUX: usequery=0)\n");
	}

	memset(&gs, 0, sizeof gs);
	st = rm_ctrl(hDisp, CMD_GET_SUPPORTED, &gs, sizeof gs);
	if (st) {
		pr_err(PFX "GET_SUPPORTED status 0x%x\n", st);
		return 0;
	}
	pr_info(PFX "displayMask 0x%08x\n", gs.displayMask);

	for (b = 0; b < 32; b++) {
		NvU32 id = 1u << b;
		bool inmask;
		int edp = -1;

		if (!(gs.displayMask & id))
			continue;

		memset(&di, 0, sizeof di);
		di.displayId = id;
		if (!rm_ctrl(hDisp, CMD_DFP_GET_INFO, &di, sizeof di))
			edp = (di.flags & DFP_FLAG_EMBEDDED_DP) ? 1 : 0;

		memset(&ms, 0, sizeof ms);
		ms.displayId = id;
		st = rm_ctrl(hDisp, CMD_GET_MUX_STATUS, &ms, sizeof ms);
		if (st) {
			pr_info(PFX "  id 0x%08x: eDP=%d dfpFlags=0x%08x  GET_MUX_STATUS 0x%x (not muxed)\n",
				id, edp, di.flags, st);
			continue;
		}

		inmask = have_q ? ((qmask & id) != 0) : true;
		pr_info(PFX "  id 0x%08x: eDP=%d dfpFlags=0x%08x%s  muxStatus 0x%08x state=%s mode=%s%s%s\n",
			id, edp, di.flags,
			(di.flags & DFP_FLAG_DYNAMIC_MUX) ? "[DYNAMIC_MUX_CAPABLE]" : "",
			ms.muxStatus, st_name(ms.muxStatus), md_name(ms.muxStatus),
			(edp == 1) ? "  <== EMBEDDED PANEL" : "",
			have_q ? (inmask ? "  [in muxDisplayMask]" :
					    "  [NOT in muxDisplayMask]") : "");
		if (!chosen && edp == 1 && inmask)
			chosen = id;
	}
	if (chosen)
		pr_info(PFX "mux display selected: 0x%08x\n", chosen);
	else
		pr_warn(PFX "no embedded-DP display selected (eDP + GET_MUX_STATUS + muxDisplayMask required)\n");
	return chosen;
}

/* Force RM to re-detect after a switch: an uncached GET_CONNECT_STATE makes
 * RM detect over the re-routed AUX instead of returning stale state. */
static void detect_now(NvU32 id, const char *tag)
{
	ConnectState cs;
	NvV32 st;

	memset(&cs, 0, sizeof cs);
	cs.flags = CONNECT_METHOD_DEFAULT;
	cs.displayMask = id;
	st = rm_ctrl(hDisp, CMD_GET_CONNECT_STATE, &cs, sizeof cs);
	pr_info(PFX "[%s] GET_CONNECT_STATE(forced) -> 0x%x displayMask=0x%08x retry=%ums %s\n",
		tag, st, cs.displayMask, cs.retryTimeMs,
		st ? "" : ((cs.displayMask & id) ? "CONNECTED" : "not connected"));
}

static void report(NvU32 id, const char *tag)
{
	MuxStatus ms;
	NvV32 st;

	memset(&ms, 0, sizeof ms);
	ms.displayId = id;
	st = rm_ctrl(hDisp, CMD_GET_MUX_STATUS, &ms, sizeof ms);
	if (st)
		pr_info(PFX "[%s] GET_MUX_STATUS status 0x%x\n", tag, st);
	else
		pr_info(PFX "[%s] state=%s mode=%s (0x%08x)\n", tag,
			st_name(ms.muxStatus), md_name(ms.muxStatus), ms.muxStatus);
}

/* ------------------------------------------------------------------------
 * Mutating RM operations (reachable only through mutation_block_reason())
 * ------------------------------------------------------------------------ */

static NvV32 do_acpi_map(NvU32 id)
{
	AcpiMap *m;
	NvV32 st;

	if (!acpiid) {
		pr_info(PFX "no ACPI panel id, skipping SET_ACPI_ID_MAPPING\n");
		return 0;
	}
	m = kzalloc(sizeof(*m), GFP_KERNEL);
	if (!m)
		return -1;
	m->mapTable[0].acpiId = acpiid;
	m->mapTable[0].displayId = id;
	m->mapTable[0].dodIndex = 0;
	st = rm_ctrl(hDisp, CMD_SET_ACPI_ID_MAP, m, sizeof(*m));
	pr_info(PFX "SET_ACPI_ID_MAPPING(acpi=0x%08x -> disp 0x%08x) -> 0x%x %s\n",
		acpiid, id, st, st ? "FAILED" : "OK");
	kfree(m);
	return st;
}

static NvV32 do_init(NvU32 id)
{
	InitMuxData init;
	NvV32 st;

	/* Refuse rather than send ids that are not this panel's: a failed
	 * INIT_MUX_DATA wedges GSP's mux state until reboot. */
	if (!manfid || manfid > 0xffff || !productid || productid > 0xffff ||
	    tconid > 0xffff) {
		pr_err(PFX "panel EDID/TCON ids missing or out of range; INIT_MUX_DATA refused\n");
		return -1;
	}
	do_acpi_map(id);
	memset(&init, 0, sizeof init);
	init.displayId = id;
	init.manfId = (u16)manfid;
	init.productId = (u16)productid;
	init.tconId = (u16)tconid;
	st = rm_ctrl(hDisp, CMD_INIT_MUX_DATA, &init, sizeof init);
	pr_info(PFX "INIT_MUX_DATA(manf=0x%04x prod=0x%04x tcon=0x%04x) -> 0x%x %s\n",
		manfid, productid, tconid, st, st ? "FAILED" : "OK");
	return st;
}

static NvU32 mux_flags(NvU32 dir)
{
	return (dir ? 1u << MUX_F_SWITCH_TYPE_SHIFT : 0) |
	       (srskip ? 1u << MUX_F_SR_SKIP_SHIFT : 0) |
	       (blskip ? 1u << MUX_F_SKIP_BACKLIGHT_SHIFT : 0);
}

/* dir: 0 = iGPU->dGPU, 1 = dGPU->iGPU.  onlyswitch: skip RUN_PRE/RUN_POST.
 * Both pre/post carry RMCTRL_FLAGS_ROUTE_TO_PHYSICAL and execute inside GSP
 * firmware, unlike SWITCH_DISP_MUX which is open-code. */
static void run_sequence(NvU32 id, NvU32 dir, NvU32 onlyswitch)
{
	PreMuxOps pre; SwitchMux sw; PostMuxOps post;
	NvU32 flags = mux_flags(dir);
	NvV32 st;

	pr_info(PFX "=== sequence %s on displayId 0x%08x flags 0x%x%s ===\n",
		dir ? "dGPU->iGPU" : "iGPU->dGPU", id, flags,
		onlyswitch ? " (switch only)" : "");

	if (!onlyswitch) {
		memset(&pre, 0, sizeof pre);
		pre.displayId = id;
		pre.flags = flags;
		pre.iGpuBrightness = clamp_val(brightness, MUX_BRIGHTNESS_MIN,
					       MUX_BRIGHTNESS_MAX);
		st = rm_ctrl(hDisp, CMD_PRE_MUX_OPS, &pre, sizeof pre);
		pr_info(PFX "RUN_PRE_MUX_OPS -> 0x%x %s preOps=%ums psrEntry=%ums (iGpuBrightness=%u)\n",
			st, st ? "" : "OK", pre.preOpsLatencyMs,
			pre.psrEntryLatencyMs, pre.iGpuBrightness);
	}

	memset(&sw, 0, sizeof sw);
	sw.displayId = id;
	sw.flags = flags;
	st = rm_ctrl(hDisp, CMD_SWITCH_MUX, &sw, sizeof sw);
	pr_info(PFX "SWITCH_DISP_MUX -> 0x%x %s muxSwitch=%ums\n",
		st, st ? "" : "OK", sw.muxSwitchLatencyMs);
	/* 0x55 = NV_ERR_NOT_READY: the mux has not settled yet; retry once. */
	if (st == 0x55) {
		msleep(500);
		memset(&sw, 0, sizeof sw);
		sw.displayId = id;
		sw.flags = flags;
		st = rm_ctrl(hDisp, CMD_SWITCH_MUX, &sw, sizeof sw);
		pr_info(PFX "SWITCH_DISP_MUX retry -> 0x%x %s muxSwitch=%ums\n",
			st, st ? "" : "OK", sw.muxSwitchLatencyMs);
	}
	msleep(100);          /* nvkms-rm.c: 100ms AUX settle */
	report(id, "after switch");
	detect_now(id, "after switch");

	if (!onlyswitch) {
		memset(&post, 0, sizeof post);
		post.displayId = id;
		post.flags = flags;
		st = rm_ctrl(hDisp, CMD_POST_MUX_OPS, &post, sizeof post);
		pr_info(PFX "RUN_POST_MUX_OPS -> 0x%x %s postOps=%ums psrExit=%ums\n",
			st, st ? "" : "OK", post.postOpsLatencyMs,
			post.psrExitLatencyMs);
		report(id, "after post");
		detect_now(id, "after post");
	}
}

/* ------------------------------------------------------------------------
 * /proc/asustufmux
 * ------------------------------------------------------------------------ */

static ssize_t asustufmux_write(struct file *f, const char __user *ubuf,
				size_t len, loff_t *off)
{
	char buf[32] = {0};
	const char *why;
	NvU32 id;

	if (len >= sizeof buf)
		return -EINVAL;
	if (copy_from_user(buf, ubuf, len))
		return -EFAULT;
	strim(buf);

	if (!rm_up)
		return -ENODEV;

	/* Read-only command: allowed in every load mode, including force=1 on a
	 * driver whose ABI differs. */
	if (!strcmp(buf, "status")) {
		pr_info(PFX "status requested\n");
		id = find_mux_display();
		if (id)
			detect_now(id, "status");
		return len;
	}

	if (strcmp(buf, "dgpu") && strcmp(buf, "igpu") &&
	    strcmp(buf, "sw-dgpu") && strcmp(buf, "sw-igpu")) {
		pr_info(PFX "commands: status | dgpu | igpu | sw-dgpu | sw-igpu\n");
		return -EINVAL;
	}

	why = mutation_block_reason();
	if (why) {
		pr_warn(PFX "REFUSED '%s': %s\n", buf, why);
		return -EPERM;
	}
	pr_info(PFX "command '%s' accepted by safety gates\n", buf);

	if (!strcmp(buf, "dgpu")) {
		id = find_mux_display();
		if (!id)
			return -ENODEV;
		if (do_init(id)) {
			pr_err(PFX "INIT failed - not switching\n");
			return -EIO;
		}
		run_sequence(id, 0, 0);
		return len;
	}

	/* Restore-style direction (to iGPU): try INIT, proceed regardless - the
	 * panel must come back even if init is unhappy. */
	if (!strcmp(buf, "igpu")) {
		id = find_mux_display();
		if (!id) {
			pr_err(PFX "GET_MUX_STATUS fails on every eDP display\n");
			pr_err(PFX "GSP's mux state may be wedged; REBOOT before retrying\n");
			return -ENODEV;
		}
		if (do_init(id))
			pr_warn(PFX "INIT failed on restore; switching anyway\n");
		run_sequence(id, 1, 0);
		return len;
	}

	if (!strcmp(buf, "sw-dgpu")) {
		id = find_mux_display();
		if (!id)
			return -ENODEV;
		if (do_init(id)) {
			pr_err(PFX "INIT failed - not switching\n");
			return -EIO;
		}
		run_sequence(id, 0, 1);
		return len;
	}

	/* sw-igpu */
	id = find_mux_display();
	if (!id)
		return -ENODEV;
	if (do_init(id))
		pr_warn(PFX "INIT failed on restore; switching anyway\n");
	run_sequence(id, 1, 1);
	return len;
}

static const struct proc_ops asustufmux_ops = {
	.proc_write = asustufmux_write,
};

static int __init asustufmux_init(void)
{
	int rc = rm_setup();

	if (rc)
		return rc;
	if (!proc_create("asustufmux", 0200, NULL, &asustufmux_ops)) {
		rm_teardown();
		return -ENOMEM;
	}
	pr_info(PFX "loaded. allow_switch=%u abi_exact=%d dmi_asus=%d nvds_ok=%d panel_ids=%d acpiid=0x%08x force=%u\n",
		allow_switch, abi_exact, dmi_asus, nvds_ok,
		(manfid && manfid <= 0xffff && productid && productid <= 0xffff),
		acpiid, force);
	if (!allow_switch)
		pr_info(PFX "read-only load (allow_switch=0): only 'status' is accepted\n");
	return 0;
}

static void __exit asustufmux_exit(void)
{
	remove_proc_entry("asustufmux", NULL);
	rm_teardown();
	pr_info(PFX "unloaded\n");
}

module_init(asustufmux_init);
module_exit(asustufmux_exit);

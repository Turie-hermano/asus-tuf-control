/*
 * drm-lut - le a LUT gamma (GAMMA_LUT / legado GETGAMMA) do CRTC ativo do painel eDP.
 *
 * Somente leitura. Serve para confirmar que o KWin realmente programou a LUT
 * do GameVisual no hardware (KMS) — e nao apenas num shader/shadow buffer.
 *
 * Uso: drm-lut [--json] [--card /dev/dri/cardN]
 * Saida JSON: card, driver, connector, crtc_id, source ("gamma_lut"|"legacy"|"none"),
 *             entries, r16[], g16[], b16[] (0..65535).
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <drm/drm.h>
#include <drm/drm_mode.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

static int get_prop_blob_lut(int fd, uint32_t crtc_id, uint16_t **r, uint16_t **g,
                             uint16_t **b, uint32_t *entries, uint32_t *blob_id,
                             int *present) {
    *present = 0;
    drmModeObjectProperties *props =
        drmModeObjectGetProperties(fd, crtc_id, DRM_MODE_OBJECT_CRTC);
    if (!props) return -1;
    int rc = -1;
    for (uint32_t i = 0; i < props->count_props; i++) {
        drmModePropertyPtr p = drmModeGetProperty(fd, props->props[i]);
        if (!p) continue;
        if (strcmp(p->name, "GAMMA_LUT") == 0) {
            *present = 1;
            uint32_t id = (uint32_t)props->prop_values[i];
            if (blob_id) *blob_id = id;
            if (id != 0) {
                drmModePropertyBlobPtr blob = drmModeGetPropertyBlob(fd, id);
                if (blob && blob->length >= sizeof(struct drm_color_lut)) {
                    uint32_t n = blob->length / sizeof(struct drm_color_lut);
                    struct drm_color_lut *lut = (struct drm_color_lut *)blob->data;
                    uint16_t *rr = calloc(n, sizeof(uint16_t));
                    uint16_t *gg = calloc(n, sizeof(uint16_t));
                    uint16_t *bb = calloc(n, sizeof(uint16_t));
                    if (rr && gg && bb) {
                        for (uint32_t k = 0; k < n; k++) {
                            rr[k] = (uint16_t)lut[k].red;
                            gg[k] = (uint16_t)lut[k].green;
                            bb[k] = (uint16_t)lut[k].blue;
                        }
                        *r = rr; *g = gg; *b = bb; *entries = n; rc = 0;
                    } else {
                        free(rr); free(gg); free(bb);
                    }
                }
                if (blob) drmModeFreePropertyBlob(blob);
            }
            drmModeFreeProperty(p);
            break;
        }
        drmModeFreeProperty(p);
    }
    drmModeFreeObjectProperties(props);
    return rc;
}

static int get_legacy_lut(int fd, uint32_t crtc_id, uint32_t size, uint16_t **r,
                          uint16_t **g, uint16_t **b, uint32_t *entries) {
    if (size == 0) return -1;
    uint16_t *rr = calloc(size, sizeof(uint16_t));
    uint16_t *gg = calloc(size, sizeof(uint16_t));
    uint16_t *bb = calloc(size, sizeof(uint16_t));
    if (!rr || !gg || !bb) { free(rr); free(gg); free(bb); return -1; }
    struct drm_mode_crtc_lut lut;
    memset(&lut, 0, sizeof(lut));
    lut.crtc_id = crtc_id;
    lut.gamma_size = size;
    lut.red = (uint64_t)(uintptr_t)rr;
    lut.green = (uint64_t)(uintptr_t)gg;
    lut.blue = (uint64_t)(uintptr_t)bb;
    if (ioctl(fd, DRM_IOCTL_MODE_GETGAMMA, &lut) != 0) {
        free(rr); free(gg); free(bb);
        return -1;
    }
    *r = rr; *g = gg; *b = bb; *entries = size;
    return 0;
}

static void print_json_array(const uint16_t *v, uint32_t n) {
    putchar('[');
    for (uint32_t i = 0; i < n; i++) printf("%s%u", i ? "," : "", v[i]);
    putchar(']');
}

int main(int argc, char **argv) {
    int json = 0;
    const char *card = NULL;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--json") == 0) json = 1;
        else if (strcmp(argv[i], "--card") == 0 && i + 1 < argc) card = argv[++i];
        else { fprintf(stderr, "uso: %s [--json] [--card /dev/dri/cardN]\n", argv[0]); return 2; }
    }

    const char *candidates[8];
    int ncand = 0;
    char paths[8][32];
    if (card) {
        candidates[ncand++] = card;
    } else {
        for (int i = 0; i < 8; i++) {
            if (access("/dev/dri/card0", F_OK) != 0 && i == 0) break;
            snprintf(paths[i], sizeof(paths[i]), "/dev/dri/card%d", i);
            if (access(paths[i], F_OK) == 0) candidates[ncand++] = paths[i];
        }
    }

    for (int ci = 0; ci < ncand; ci++) {
        int fd = open(candidates[ci], O_RDWR | O_CLOEXEC);
        if (fd < 0) fd = open(candidates[ci], O_RDONLY | O_CLOEXEC);
        if (fd < 0) continue;
        drmVersionPtr ver = drmGetVersion(fd);
        const char *driver = ver ? ver->name : "?";
        drmModeRes *res = drmModeGetResources(fd);
        if (!res) { if (ver) drmFreeVersion(ver); close(fd); continue; }
        for (int i = 0; i < res->count_connectors; i++) {
            drmModeConnector *conn = drmModeGetConnector(fd, res->connectors[i]);
            if (!conn) continue;
            if (conn->connector_type != DRM_MODE_CONNECTOR_eDP ||
                conn->connection != DRM_MODE_CONNECTED || conn->encoder_id == 0) {
                drmModeFreeConnector(conn);
                continue;
            }
            drmModeEncoder *enc = drmModeGetEncoder(fd, conn->encoder_id);
            uint32_t crtc_id = enc ? enc->crtc_id : 0;
            if (enc) drmModeFreeEncoder(enc);
            if (!crtc_id) { drmModeFreeConnector(conn); continue; }
            drmModeCrtc *crtc = drmModeGetCrtc(fd, crtc_id);
            uint32_t gamma_size = crtc ? crtc->gamma_size : 0;
            int w = crtc ? crtc->width : 0, h = crtc ? crtc->height : 0;
            if (crtc) drmModeFreeCrtc(crtc);

            uint16_t *r = NULL, *g = NULL, *b = NULL;
            uint32_t entries = 0, blob_id = 0;
            int present = 0, rc = -1;
            const char *source = "none";
            rc = get_prop_blob_lut(fd, crtc_id, &r, &g, &b, &entries, &blob_id, &present);
            if (rc == 0) source = "gamma_lut";
            else if (!present || blob_id == 0) {
                /* Sem blob GAMMA_LUT: tenta a interface legada (se houver suporte). */
                uint32_t legacy_size = gamma_size;
                if (legacy_size == 0) legacy_size = 256;
                if (get_legacy_lut(fd, crtc_id, legacy_size, &r, &g, &b, &entries) == 0) {
                    source = "legacy";
                    rc = 0;
                }
            }

            if (json) {
                printf("{\"card\":\"%s\",\"driver\":\"%s\",\"connector\":\"eDP-%d\","
                       "\"crtc_id\":%u,\"width\":%d,\"height\":%d,\"gamma_size\":%u,"
                       "\"gamma_lut_present\":%s,\"blob_id\":%u,\"source\":\"%s\","
                       "\"entries\":%u",
                       candidates[ci], driver, conn->connector_type_id, crtc_id, w, h,
                       gamma_size, present ? "true" : "false", blob_id, source, entries);
                if (rc == 0) {
                    printf(",\"r16\":"); print_json_array(r, entries);
                    printf(",\"g16\":"); print_json_array(g, entries);
                    printf(",\"b16\":"); print_json_array(b, entries);
                }
                printf("}\n");
            } else {
                printf("card=%s driver=%s connector=eDP-%d crtc=%u mode=%dx%d gamma_size=%u "
                       "gamma_lut_present=%s blob_id=%u source=%s entries=%u\n",
                       candidates[ci], driver, conn->connector_type_id, crtc_id, w, h,
                       gamma_size, present ? "yes" : "no", blob_id, source, entries);
                if (rc == 0) {
                    printf("  R[0,64,128,192,255] = ");
                    for (int k = 0; k < 5; k++) {
                        uint32_t idx = (entries - 1) * (uint32_t)k / 4;
                        printf("%u%s", r[idx], k < 4 ? "," : "\n");
                    }
                    printf("  G[0,64,128,192,255] = ");
                    for (int k = 0; k < 5; k++) {
                        uint32_t idx = (entries - 1) * (uint32_t)k / 4;
                        printf("%u%s", g[idx], k < 4 ? "," : "\n");
                    }
                    printf("  B[0,64,128,192,255] = ");
                    for (int k = 0; k < 5; k++) {
                        uint32_t idx = (entries - 1) * (uint32_t)k / 4;
                        printf("%u%s", b[idx], k < 4 ? "," : "\n");
                    }
                }
            }
            free(r); free(g); free(b);
            drmModeFreeConnector(conn);
            drmModeFreeResources(res);
            if (ver) drmFreeVersion(ver);
            close(fd);
            return rc == 0 ? 0 : 3;
        }
        drmModeFreeResources(res);
        if (ver) drmFreeVersion(ver);
        close(fd);
    }
    if (json) printf("{\"error\":\"nenhum conector eDP conectado com CRTC ativo encontrado\"}\n");
    else fprintf(stderr, "nenhum conector eDP conectado com CRTC ativo encontrado\n");
    return 4;
}

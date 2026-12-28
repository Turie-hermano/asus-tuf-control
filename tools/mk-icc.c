/*
 * mk-icc - gera um perfil ICC de display sRGB com tag 'vcgt' (3x256, 16 bits).
 *
 * O KWin 6.8 le a tag vcgt de perfis ICC atribuidos ao output (IccProfile::vcgt)
 * e a aplica no pipeline de cor do output (KMS GAMMA_LUT quando possivel).
 * Assim a LUT 1D do GameVisual e aplicada no scanout, inclusive com direct scanout.
 *
 * Uso: mk-icc <saida.icc> <lut.rgb8> [descricao]
 *   lut.rgb8: 768 bytes = R[256] + G[256] + B[256], valores 0..255.
 *
 * Dependencia: lcms2 (liblcms2). Compilado por bin/asustuf-build-tools.
 */
#include <lcms2.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "uso: %s <saida.icc> <lut.rgb8> [descricao]\n", argv[0]);
        return 2;
    }
    const char *out = argv[1];
    const char *raw_path = argv[2];
    const char *desc = argc > 3 ? argv[3] : "asustuf GameVisual LUT";

    FILE *f = fopen(raw_path, "rb");
    if (!f) { perror(raw_path); return 1; }
    unsigned char raw[768];
    if (fread(raw, 1, sizeof(raw), f) != sizeof(raw) || fgetc(f) != EOF) {
        fprintf(stderr, "ERRO: %s nao tem exatamente 768 bytes\n", raw_path);
        fclose(f);
        return 1;
    }
    fclose(f);

    cmsHPROFILE profile = cmsCreate_sRGBProfile();
    if (!profile) { fprintf(stderr, "ERRO: cmsCreate_sRGBProfile\n"); return 1; }

    cmsUInt16Number tables[3][256];
    for (int c = 0; c < 3; c++)
        for (int i = 0; i < 256; i++)
            tables[c][i] = (cmsUInt16Number)raw[c * 256 + i] * 257u;

    cmsToneCurve *curves[3];
    for (int c = 0; c < 3; c++) {
        curves[c] = cmsBuildTabulatedToneCurve16(NULL, 256, tables[c]);
        if (!curves[c]) { fprintf(stderr, "ERRO: cmsBuildTabulatedToneCurve16\n"); return 1; }
    }

    if (!cmsWriteTag(profile, cmsSigVcgtTag, curves)) {
        fprintf(stderr, "ERRO: cmsWriteTag(vcgt)\n");
        return 1;
    }
    /* cmsWriteTag copia os dados; podemos liberar as curvas. */
    for (int c = 0; c < 3; c++) cmsFreeToneCurve(curves[c]);

    cmsMLU *mlu = cmsMLUalloc(NULL, 1);
    if (mlu) {
        cmsMLUsetASCII(mlu, "en", "US", desc);
        cmsWriteTag(profile, cmsSigProfileDescriptionTag, mlu);
        cmsMLUfree(mlu);
    }

    if (!cmsSaveProfileToFile(profile, out)) {
        fprintf(stderr, "ERRO: cmsSaveProfileToFile(%s)\n", out);
        cmsCloseProfile(profile);
        return 1;
    }
    cmsCloseProfile(profile);

    /* Verificacao de leitura: o proprio lcms precisa devolver 3 curvas de 256. */
    cmsHPROFILE check = cmsOpenProfileFromFile(out, "r");
    if (!check || cmsGetDeviceClass(check) != cmsSigDisplayClass ||
        cmsGetColorSpace(check) != cmsSigRgbData || cmsGetPCS(check) != cmsSigXYZData) {
        fprintf(stderr, "ERRO: perfil gerado invalido (%s)\n", out);
        if (check) cmsCloseProfile(check);
        return 1;
    }
    cmsToneCurve **got = (cmsToneCurve **)cmsReadTag(check, cmsSigVcgtTag);
    if (!got || !got[0] || cmsGetToneCurveEstimatedTableEntries(got[0]) != 256) {
        fprintf(stderr, "ERRO: tag vcgt nao relida corretamente\n");
        cmsCloseProfile(check);
        return 1;
    }
    for (int c = 0; c < 3; c++) {
        const cmsUInt16Number *t = cmsGetToneCurveEstimatedTable(got[c]);
        for (int i = 0; i < 256; i++) {
            if (t[i] != tables[c][i]) {
                fprintf(stderr, "ERRO: vcgt[%d][%d]=%u != %u\n", c, i, t[i], tables[c][i]);
                cmsCloseProfile(check);
                return 1;
            }
        }
    }
    cmsCloseProfile(check);
    return 0;
}

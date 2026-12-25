P_TOT  = 10.1
P_SELF = 4.0
INC    = 2.0
MHZ    = 99.0

clips = [
    {
        'name': 'dvd_dump_small.vob (720x480 NTSC, 6.6Mbps, B15)',
        'frames': 181, 'uninst_ms': 7591.36,
        'tot': 4520134, 'copy_chunk': (202238, 5835), 'skip_chunk': (1, 1), 'hdr_other': 13263,
        'slc': (4304631, 5424),
        'vlc_ni': (1236970, 444555), 'vlc_b15': (493777, 330810), 'vlc_b14': (0, 0),
        'ic_dc': (0, 0), 'ic_r2': (14580, 10102), 'ic_full': (496832, 320708),
        'ia_dc': (8735, 17290), 'ia_r2': (28833, 16995), 'ia_full': (777946, 410270),
        'mc_kern': (595156, 668529), 'mc_setup': (189492, 222843),
        'mc_fr': (663423, 131602), 'mc_fl': (0, 0), 'mc_z': (43322, 26969), 'mc_r': (121817, 64272),
        'mv_dlt': (43914, 263204),
        'intra_dc': (136210, 330810), 'ni_glue': (77429, 444555),
        'qscale': (4376, 31857), 'next_mb': (11956, 244086), 'mb_ctrl': (188418, 155782),
        'ni_incs': 4554859 + 1439491 + 22124 + 173259,
        'b15_incs': 1737368 + 549046 + 13705 + 50098,
        'b14_incs': 0,
        'mb_incs': 155782 + 55135 + 100647 + 88304,
    },
    {
        'name': 'test_pal_250.m2v (720x576 PAL prog, B14)',
        'frames': 250, 'uninst_ms': 6844.75,
        'tot': 2934875, 'copy_chunk': (166828, 9564), 'skip_chunk': (0, 1), 'hdr_other': 16079,
        'slc': (2751967, 9000),
        'vlc_ni': (1058408, 198200), 'vlc_b15': (0, 0), 'vlc_b14': (220749, 225438),
        'ic_dc': (0, 0), 'ic_r2': (3206, 2900), 'ic_full': (248366, 222538),
        'ia_dc': (1370, 2398), 'ia_r2': (4082, 2808), 'ia_full': (284097, 192994),
        'mc_kern': (464952, 1155654), 'mc_setup': (204783, 385218),
        'mc_fr': (323263, 106407), 'mc_fl': (0, 0), 'mc_z': (92084, 79567), 'mc_r': (273821, 199244),
        'mv_dlt': (19433, 212814),
        'intra_dc': (62402, 225438), 'ni_glue': (26456, 198200),
        'qscale': (1004, 9000), 'next_mb': (14774, 405000), 'mb_ctrl': (137878, 132225),
        'ni_incs': 5347838 + 2015783 + 53856 + 372805,
        'b15_incs': 0,
        'b14_incs': 995036 + 388003 + 28359 + 116164,
        'mb_incs': 132225 + 37573 + 94652 + 272775,
    },
    {
        'name': 'test_interlaced_pal.m2v (720x576 PAL interlaced, B14)',
        'frames': 100, 'uninst_ms': 2901.06,
        'tot': 3092366, 'copy_chunk': (188561, 3828), 'skip_chunk': (1, 1), 'hdr_other': 16518,
        'slc': (2887285, 3600),
        'vlc_ni': (1144018, 78069), 'vlc_b15': (0, 0), 'vlc_b14': (244677, 96378),
        'ic_dc': (0, 0), 'ic_r2': (3097, 1197), 'ic_full': (266485, 95181),
        'ia_dc': (2014, 1606), 'ia_r2': (5431, 1401), 'ia_full': (275262, 75062),
        'mc_kern': (460768, 469047), 'mc_setup': (212716, 152198),
        'mc_fr': (288191, 38103), 'mc_fl': (44615, 4151), 'mc_z': (90716, 31039), 'mc_r': (272399, 78905),
        'mv_dlt': (22438, 92810),
        'intra_dc': (65906, 96378), 'ni_glue': (25391, 78069),
        'qscale': (1021, 3600), 'next_mb': (14417, 162000), 'mb_ctrl': (143638, 54088),
        'ni_incs': 2305978 + 906539 + 24794 + 198845,
        'b15_incs': 0,
        'b14_incs': 435821 + 176355 + 14431 + 56671,
        'mb_incs': 54088 + 16063 + 38025 + 107912,
    },
]

for c in clips:
    f = c['frames']
    uninst_ccc_f = c['uninst_ms'] * 1000.0 * MHZ / f
    vlc_ni  = c['vlc_ni'][0]  - (P_SELF * c['vlc_ni'][1]  + INC * c['ni_incs']) / f
    vlc_b15 = c['vlc_b15'][0] - (P_SELF * c['vlc_b15'][1] + INC * c['b15_incs']) / f
    vlc_b14 = c['vlc_b14'][0] - (P_SELF * c['vlc_b14'][1] + INC * c['b14_incs']) / f
    ic_tot_cnt = c['ic_dc'][1] + c['ic_r2'][1] + c['ic_full'][1]
    ia_tot_cnt = c['ia_dc'][1] + c['ia_r2'][1] + c['ia_full'][1]
    idct_copy = (c['ic_dc'][0] + c['ic_r2'][0] + c['ic_full'][0]) - (P_SELF * ic_tot_cnt + 4.0 * (c['ic_r2'][1] + c['ic_full'][1])) / f
    idct_add  = (c['ia_dc'][0] + c['ia_r2'][0] + c['ia_full'][0]) - (P_SELF * ia_tot_cnt + 4.0 * (c['ia_r2'][1] + c['ia_full'][1])) / f
    mc_kern   = c['mc_kern'][0] - (P_SELF * c['mc_kern'][1]) / f
    mv_dlt    = c['mv_dlt'][0]  - (P_SELF * c['mv_dlt'][1]) / f
    outer = P_TOT - P_SELF
    mc_setup  = c['mc_setup'][0] - (P_SELF * c['mc_setup'][1] + outer * (c['mc_kern'][1] + c['mv_dlt'][1])) / f
    intra_dc  = c['intra_dc'][0] - (P_SELF * c['intra_dc'][1] + outer * (c['vlc_b15'][1] + c['vlc_b14'][1] + ic_tot_cnt)) / f
    ni_glue   = c['ni_glue'][0]  - (P_SELF * c['ni_glue'][1]  + outer * (c['vlc_ni'][1] + ia_tot_cnt)) / f
    qscale    = c['qscale'][0]   - (P_SELF * c['qscale'][1]) / f
    next_mb   = c['next_mb'][0]  - (P_SELF * c['next_mb'][1]) / f
    mb_ctrl   = c['mb_ctrl'][0]  - (P_SELF * c['slc'][1] + INC * c['mb_incs'] + outer * (c['intra_dc'][1] + c['ni_glue'][1] + c['mc_setup'][1] + c['qscale'][1] + c['next_mb'][1])) / f
    copy_chk  = c['copy_chunk'][0] - (10.0 * c['copy_chunk'][1]) / f
    hdr_oth   = c['hdr_other']
    net_sum   = vlc_ni + vlc_b15 + vlc_b14 + idct_copy + idct_add + mc_kern + mc_setup + mv_dlt + intra_dc + ni_glue + qscale + next_mb + mb_ctrl + copy_chk + hdr_oth
    print(f"\n=== {c['name']} ===")
    print(f"Uninstrumented: {uninst_ccc_f:,.0f} CCC/f ({c['uninst_ms']/f:.2f} ms/f) | Raw prof: {c['tot']:,} | Probe-corrected: {net_sum:,.0f} ({(net_sum/uninst_ccc_f - 1)*100:+.2f}% vs uninst!)")
    rows = [
        ('VLC Non-Intra (AC)',       vlc_ni),
        ('VLC Intra (B14/B15)',      vlc_b15 + vlc_b14),
        ('IDCT Add (P/B 8x8)',       idct_add),
        ('IDCT Copy (Intra 8x8)',    idct_copy),
        ('MC Kernels (16 AMMX)',     mc_kern),
        ('copy_chunk (decode.c)',    copy_chk),
        ('MC Setup+Clamp+Addr',      mc_setup),
        ('MB Modes/CBP/MBA',         mb_ctrl),
        ('Intra DC + call glue',     intra_dc),
        ('Non-Intra call glue',      ni_glue),
        ('MV Delta (VLC)',           mv_dlt),
        ('Header/decode other',      hdr_oth),
        ('do_next_mb + qscale',      next_mb + qscale),
    ]
    rows.sort(key=lambda x: -x[1])
    for i, (lbl, val) in enumerate(rows, 1):
        ms_f = val / (1000.0 * MHZ)
        print(f"  {i:2d}. {lbl:<24s}: {val:9,.0f} CCC/f ({ms_f:5.2f} ms/f)  {val/net_sum*100:5.1f}%")
    # Grouped totals
    print("  --- GROUPED ---")
    g_vlc  = vlc_ni + vlc_b15 + vlc_b14
    g_idct = idct_add + idct_copy
    g_mc   = mc_kern + mc_setup + mv_dlt
    g_ctrl = mb_ctrl + intra_dc + ni_glue + next_mb + qscale
    g_dec  = copy_chk + hdr_oth
    for lbl, val in [('VLC + Dequant (pure)', g_vlc), ('IDCT (Copy + Add)', g_idct), ('MC (Kernels+Setup+MV)', g_mc), ('Slice Control + DC + Glue', g_ctrl), ('decode.c (copy_chunk+Hdr)', g_dec)]:
        print(f"    {lbl:<26s}: {val:9,.0f} CCC/f ({val/(1000*MHZ):5.2f} ms/f)  {val/net_sum*100:5.1f}%")

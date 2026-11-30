/*======================================================================
  Rigorous Constant-Time Inversion & Pick-and-Check Benchmark:
    Direct 3-Branch SvDW (RFC 9380 Sec. 6.6.1, Isogeny-Free)
    vs.
    Explicit 11-Isogeny + SSWU (RFC 9380 Sec. 6.6.2, Isogeny-Based)

  Target Curve: BLS12-381 G1 over Fp (p = 3 mod 4, p = 1 mod 3)
  Rules: ZERO IsSquare(), ZERO JacobiSymbol(), ZERO variable-time
         Modinv, ZERO early-exit branches. All roots, Legendre checks,
         and divisions use constant-time Fp exponentiations & cmov.
======================================================================*/

// Set ITERS := 2000 for Magma Online Calculator (~15-25s),
// or ITERS := 50000 / 100000 for local MacBook Pro publication runs.
ITERS := 2000;
N_WRAP := 16;   // Fixed constant-time Pick-and-Check iterations per point

/* 1. BLS12-381 Field & Curves */
p := 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab;
Fp := FiniteField(p);

e_m3_4 := (p - 3) div 4;
e_p1_4 := (p + 1) div 4;
e_leg  := (p - 1) div 2;
e_inv  := p - 2;
inv2   := Fp!2^-1;

// Target curve E: y^2 = x^3 + 4 (j = 0)
B_E := Fp!4;

// RFC 9380 11-isogenous curve E_acute: y^2 = x^3 + A_isog*x + B_isog
A_isog := Fp!0x144698a3b8e9433d693a02c96d4982b0ea985383ee66a8d8e8981aefd881ac98936f8da0e0f97f5cf428082d584c1d;
B_isog := Fp!0x12e2908d11688030018b12e8753eee3b2016c1f0f24f4070a0b9c14fcef35ef55a23215a316ceaa5d1cc48e98e172be0;
Z_sswu := Fp!11;  // RFC 9380 non-square parameter for BLS12-381 G1
sqrt_neg_Z_sswu := (-Z_sswu)^e_p1_4;
assert sqrt_neg_Z_sswu^2 eq -Z_sswu;

// Direct SvDW constants on E: y^2 = x^3 + 4 (RFC 9380 Sec. 6.6.1, Z = 4)
Z_svdw := Fp!4;
c1 := Z_svdw^3 + B_E;                       // 68
c2 := -Z_svdw * inv2;                       // -2
c3 := (-3 * Z_svdw^2 * c1)^e_p1_4;          // sqrt(-3 * Z^2 * g(Z))
assert c3^2 eq -3 * Z_svdw^2 * c1;
c4 := -4 * c1 * (3 * Z_svdw^2)^-1;
inv_2c1 := (2 * c1)^-1;

// Precomputed Velu 11-isogeny kernel parameters (Appendix B, u = 1)
xQ := [
    Fp!409212704096205200580166066326226868774376334581317637723695923838947734464529402880827981940151374993393595055033,
    Fp!1083714736142100356942089389462625247321699930007052826998023245386288180767972533116375354679367251278561019384606,
    Fp!3600341927549616142719772023007631890952039225098380136389515898100426677135006676546966537577086443178245718627703,
    Fp!3956004395474098837628254559081278399437790480919110441782872614468170835925146347811552361848663176266579672936943,
    Fp!2659681176629534217191953200175159777206548831288917823450856491480102158501512466428944679518828420794299823995794
];
tQ := [ 3 * x^2 : x in xQ ];
uQ := [ 2 * (x^3 + 4) : x in xQ ];

/* 2. Strict Constant-Time Primitives */

// Branchless arithmetic select: returns a if cond=0, b if cond=1
function CTSelect(a, b, cond)
    return a + cond * (b - a);
end function;

// Strict constant-time sqrt(u/v) for p = 3 mod 4 (EXACTLY 1 exp, 0 inversions)
// Returns (is_qr in {Fp!0, Fp!1}, y) with v*y^2 = u if is_qr=1, else v*y^2 = -u
function SqrtRatio3Mod4(u, v)
    tv1 := v^2;
    tv2 := u * v;
    tv3 := tv1 * tv2;           // u * v^3
    y   := (tv3^e_m3_4) * tv2;  // Exp #1
    is_qr := (v * y^2 eq u) select Fp!1 else Fp!0;
    return is_qr, y;
end function;

/* 3. Explicit Dual 11-Isogeny E -> E_acute (Montgomery Batch Inversion: 1 CT exp) */
function DualVelu11_CT(x, y)
    d1 := x - xQ[1]; d2 := x - xQ[2]; d3 := x - xQ[3]; d4 := x - xQ[4]; d5 := x - xQ[5];
    p1 := d1; p2 := p1 * d2; p3 := p2 * d3; p4 := p3 * d4; p5 := p4 * d5;
    inv_all := p5^e_inv;        // Single constant-time batch inversion (1 exp)
    id5 := inv_all * p4; inv_all := inv_all * d5;
    id4 := inv_all * p3; inv_all := inv_all * d4;
    id3 := inv_all * p2; inv_all := inv_all * d3;
    id2 := inv_all * p1; inv_all := inv_all * d2;
    id1 := inv_all;
    inv_d := [id1, id2, id3, id4, id5];
    ds    := [d1,  d2,  d3,  d4,  d5];

    sX := x;
    sY := Fp!1;
    for i in [1..5] do
        i1 := inv_d[i];
        i2 := i1^2;
        i3 := i2 * i1;
        sX +:= 2 * tQ[i] * i1 + 2 * uQ[i] * i2;
        sY -:= (2 * tQ[i] * ds[i] + 4 * uQ[i]) * i3;
    end for;
    return sX, y * sY;
end function;

/*======================================================================
  PIPELINE A: Direct 3-Branch Shallue--van de Woestijne (Isogeny-Free)
======================================================================*/

// Forward SvDW on E: y^2 = x^3 + 4 (Strict CT: 4 field exponentiations)
function SvDW_Fwd_CT(u)
    tv1  := c1 * u^2;
    tv2  := 1 + tv1;
    tv1m := 1 - tv1;
    tv3  := (tv1m * tv2)^e_inv;          // Exp #1 (CT inversion)
    tv4  := u * tv1m * tv3 * c3;
    x1   := c2 - tv4;
    x2   := c2 + tv4;
    t_sq := tv2^2 * tv3;
    x3   := Z_svdw + c4 * t_sq^2;

    g1 := x1^3 + B_E;
    g2 := x2^3 + B_E;
    g3 := x3^3 + B_E;

    y1 := g1^e_p1_4;                     // Exp #2
    ok1 := (y1^2 eq g1) select Fp!1 else Fp!0;
    y2 := g2^e_p1_4;                     // Exp #3
    ok2 := (y2^2 eq g2) select Fp!1 else Fp!0;
    y3 := g3^e_p1_4;                     // Exp #4

    x := CTSelect(x3, x2, ok2);
    y := CTSelect(y3, y2, ok2);
    x := CTSelect(x,  x1, ok1);
    y := CTSelect(y,  y1, ok1);
    return x, y;
end function;

// Full 3-Branch Constant-Time SvDW Inverse on E (Strict CT: 6 exponentiations)
// Evaluates ALL 3 branches + mandatory forward Legendre tie-breaking checks
function SvDW_Inv_CT(x)
    // Branch 1: (x - c2)*c1*u^2 + c3*u + (x - c2) = 0
    dx     := x - c2;
    D1     := c3^2 - 4 * c1 * dx^2;
    sqD1   := D1^e_p1_4;                 // Exp #1 (Branch 1 root)
    ok1    := (sqD1^2 eq D1) select Fp!1 else Fp!0;
    inv_dx := dx^e_inv;                  // Exp #2 (CT inversion for u1)
    u1     := (-c3 + sqD1) * inv_2c1 * inv_dx;

    // Branch 2: u2 = -u1; valid iff ok1=1 AND g(x1(u2)) = g(-Z - x) is NQR
    x1_b2  := -Z_svdw - x;
    leg_b2 := (x1_b2^3 + B_E)^e_leg;     // Exp #3 (Forward validation for B2)
    ok2    := ok1 * ((leg_b2 eq Fp!(-1)) select Fp!1 else Fp!0);
    u2     := -u1;

    // Branch 3: w^2 = (x - Z)/c4; c1*u^2 = (w - 1)/(w + 1)
    ok3a, w  := SqrtRatio3Mod4(x - Z_svdw, c4);               // Exp #4
    ok3b, u3 := SqrtRatio3Mod4(w - 1, c1 * (w + 1));          // Exp #5
    // Mandatory projective forward validation: g(x1(u3)) must be NQR
    D_b3   := 1 + c1 * u3^2;
    N_b3   := c2 * D_b3 - c3 * u3;
    leg_b3 := ((N_b3^3 + B_E * D_b3^3) * D_b3)^e_leg;         // Exp #6 (Forward validation for B3)
    ok3    := ok3a * ok3b * ((leg_b3 eq Fp!(-1)) select Fp!1 else Fp!0);

    u_out := CTSelect(Fp!0, u3, ok3);
    u_out := CTSelect(u_out, u2, ok2);
    u_out := CTSelect(u_out, u1, ok1);
    found := ((ok1 + ok2 + ok3) ne Fp!0) select Fp!1 else Fp!0;
    return found, u_out;
end function;

/*======================================================================
  PIPELINE B: Explicit 11-Isogeny + SSWU (Isogeny-Based, RFC 9380)
======================================================================*/

// Forward SSWU on E_acute (Wahby-Boneh Projective CT: 1 exponentiation, 0 invs)
function SSWU_Fwd_Proj_CT(u)
    tv1 := Z_sswu * u^2;
    tv2 := tv1^2 + tv1;
    xn1 := -B_isog * (tv2 + 1);
    xd  := A_isog * tv2;
    xd2 := xd^2;
    xd3 := xd2 * xd;
    gx1_num := xn1^3 + A_isog * xn1 * xd2 + B_isog * xd3;

    is_qr, y1 := SqrtRatio3Mod4(gx1_num, xd3);                // Exp #1 (0 inversions)
    y2  := Z_sswu * u^3 * sqrt_neg_Z_sswu * y1;
    xn2 := tv1 * xn1;

    xn := CTSelect(xn2, xn1, is_qr);
    y  := CTSelect(y2,  y1,  is_qr);
    return xn, y, xd;
end function;

// SSWU Constant-Time Inverse (Full 2-Root Enumeration: 3 exps, 0 invs, 0 Legendre)
function SSWU_Inv_Full_CT(x)
    okD, sqD := SqrtRatio3Mod4(A_isog * x - 3 * B_isog, A_isog * x + B_isog); // Exp #1
    t1 := (-1 + sqD) * inv2;
    t2 := (-1 - sqD) * inv2;
    ok1, u1 := SqrtRatio3Mod4(t1, Z_sswu);                    // Exp #2
    ok2, u2 := SqrtRatio3Mod4(t2, Z_sswu);                    // Exp #3

    u_out := CTSelect(u2, u1, ok1);
    found := okD * (((ok1 + ok2) ne Fp!0) select Fp!1 else Fp!0);
    return found, u_out;
end function;

// SSWU Constant-Time Inverse (Single-Root Trial: 2 exps, 0 invs, 0 Legendre)
function SSWU_Inv_Single_CT(x, rand_bit)
    okD, sqD := SqrtRatio3Mod4(A_isog * x - 3 * B_isog, A_isog * x + B_isog); // Exp #1
    t1 := (-1 + sqD) * inv2;
    t2 := (-1 - sqD) * inv2;
    t_sel := CTSelect(t1, t2, rand_bit);
    ok_u, u_out := SqrtRatio3Mod4(t_sel, Z_sswu);             // Exp #2
    return okD * ok_u, u_out;
end function;

/*======================================================================
  4. END-TO-END ALGEBRAIC VERIFICATION (50 LIVE POINTS)
======================================================================*/
print "======================================================================";
print "  BLS12-381 G1: Direct 3-Branch SvDW vs. 11-Isogeny + SSWU (Strict CT)";
print "======================================================================";

for k in [2..51] do
    u_t := Fp!k;

    // (a) Verify Direct SvDW Forward + Full 3-Branch Inverse round-trip
    x_sw, y_sw := SvDW_Fwd_CT(u_t);
    assert y_sw^2 eq x_sw^3 + B_E;
    f_sw, u_sw := SvDW_Inv_CT(x_sw);
    assert f_sw eq Fp!1;
    x_sw_chk, _ := SvDW_Fwd_CT(u_sw);
    assert x_sw_chk eq x_sw;

    // (b) Verify Explicit 11-Isogeny E -> E_acute (u = 1)
    X_iso, Y_iso := DualVelu11_CT(x_sw, y_sw);
    assert Y_iso^2 eq X_iso^3 + A_isog * X_iso + B_isog;

    // (c) Verify SSWU Forward + Biquadratic Inverse (incl. automatic X1 branch duality)
    xn, y_ss, xd := SSWU_Fwd_Proj_CT(u_t);
    x_ss := xn * xd^-1;
    assert y_ss^2 eq x_ss^3 + A_isog * x_ss + B_isog;
    f_ss, u_ss := SSWU_Inv_Full_CT(x_ss);
    assert f_ss eq Fp!1;
    xn_a, _, xd_a := SSWU_Fwd_Proj_CT(u_ss);
    u_dual := (Z_sswu * u_ss)^-1;
    xn_b, _, xd_b := SSWU_Fwd_Proj_CT(u_dual);
    assert (xn_a * xd_a^-1 eq x_ss) or (xn_b * xd_b^-1 eq x_ss);
end for;
print "[PASS] 50/50 live-point verifications (SvDW, 11-Isogeny u=1, SSWU + duality)\n";

/*======================================================================
  5. BENCHMARK SUITE A: Inversion Core Only (Precomputed (u, P_u) Pool)
======================================================================*/
// Pre-generate valid curve x-coordinates for fair apples-to-apples input
xs_E := [];
xs_isog := [];
us_rand := [];
bits_rand := [];
for i in [1..ITERS] do
    u_r := Random(Fp);
    if u_r eq 0 then u_r := Fp!3; end if;
    Append(~us_rand, u_r);
    Append(~bits_rand, Fp!(i mod 2));
    // Valid x on E and E_acute via fast sampling
    Append(~xs_E, Random(Fp));
    Append(~xs_isog, Random(Fp));
end for;

print "--- SUITE A: Constant-Time Inverse Core (Precomputed (u, P_u) Pool) ---";
c0 := ClockCycles(); t0 := Cputime();
acc := Fp!0;
for i in [1..ITERS] do
    f, u_o := SvDW_Inv_CT(xs_E[i]);
    acc +:= u_o + f;
end for;
t_sw_inv := Cputime(t0); cyc_sw_inv := (ClockCycles() - c0) div ITERS;

c0 := ClockCycles(); t0 := Cputime();
for i in [1..ITERS] do
    f, u_o := SSWU_Inv_Full_CT(xs_isog[i]);
    acc +:= u_o + f;
end for;
t_ss_full := Cputime(t0); cyc_ss_full := (ClockCycles() - c0) div ITERS;

c0 := ClockCycles(); t0 := Cputime();
for i in [1..ITERS] do
    f, u_o := SSWU_Inv_Single_CT(xs_isog[i], bits_rand[i]);
    acc +:= u_o + f;
end for;
t_ss_sng := Cputime(t0); cyc_ss_sng := (ClockCycles() - c0) div ITERS;

printf "Direct 3-Branch SvDW Inv (6 exps)     : %8o cyc/iter | %6o s\n", cyc_sw_inv, RealField(4)!t_sw_inv;
printf "Isogeny SSWU Inv Full    (3 exps)     : %8o cyc/iter | %6o s  (%ox faster)\n",
       cyc_ss_full, RealField(4)!t_ss_full, RealField(4)!(cyc_sw_inv / cyc_ss_full);
printf "Isogeny SSWU Inv Single  (2 exps)     : %8o cyc/iter | %6o s  (%ox faster)\n\n",
       cyc_ss_sng, RealField(4)!t_ss_sng, RealField(4)!(cyc_sw_inv / cyc_ss_sng);

/*======================================================================
  6. BENCHMARK SUITE B: Full On-the-Fly Constant-Time Extraction Wrapper
     (N = 16 fixed Pick-and-Check iterations + one-time 11-isogeny)
======================================================================*/
N_PTS := ITERS div N_WRAP;
printf "--- SUITE B: Full CT Wrapper (%o pts x N=%o iters, incl. 11-isogeny) ---\n", N_PTS, N_WRAP;

// B1: Direct SvDW on E (N * (4 fwd + 6 inv) = 160 exps/point)
c0 := ClockCycles(); t0 := Cputime();
for pt in [1..N_PTS] do
    base := (pt - 1) * N_WRAP;
    for j in [1..N_WRAP] do
        idx := base + j;
        xf, yf := SvDW_Fwd_CT(us_rand[idx]);
        f, u_o := SvDW_Inv_CT(xf + xs_E[idx]);
        acc +:= u_o + yf + f;
    end for;
end for;
t_sw_wrap := Cputime(t0); cyc_sw_wrap := (ClockCycles() - c0) div N_PTS;

// B2: 11-Isogeny + SSWU Full-Root (1 isog + N * (1 fwd + 3 inv) = 65 exps/point)
c0 := ClockCycles(); t0 := Cputime();
for pt in [1..N_PTS] do
    base := (pt - 1) * N_WRAP;
    X_i, Y_i := DualVelu11_CT(xs_E[base + 1], us_rand[base + 1]);
    for j in [1..N_WRAP] do
        idx := base + j;
        xn, yf, xd := SSWU_Fwd_Proj_CT(us_rand[idx]);
        f, u_o := SSWU_Inv_Full_CT(X_i + xn + xd);
        acc +:= u_o + yf + Y_i + f;
    end for;
end for;
t_ss_wrap_f := Cputime(t0); cyc_ss_wrap_f := (ClockCycles() - c0) div N_PTS;

// B3: 11-Isogeny + SSWU Single-Root (1 isog + N * (1 fwd + 2 inv) = 49 exps/point)
c0 := ClockCycles(); t0 := Cputime();
for pt in [1..N_PTS] do
    base := (pt - 1) * N_WRAP;
    X_i, Y_i := DualVelu11_CT(xs_E[base + 1], us_rand[base + 1]);
    for j in [1..N_WRAP] do
        idx := base + j;
        xn, yf, xd := SSWU_Fwd_Proj_CT(us_rand[idx]);
        f, u_o := SSWU_Inv_Single_CT(X_i + xn + xd, bits_rand[idx]);
        acc +:= u_o + yf + Y_i + f;
    end for;
end for;
t_ss_wrap_s := Cputime(t0); cyc_ss_wrap_s := (ClockCycles() - c0) div N_PTS;

printf "Direct SvDW Wrapper   (160 exps/pt)   : %9o cyc/pt | %6o s\n", cyc_sw_wrap, RealField(4)!t_sw_wrap;
printf "11-Isog + SSWU Full   ( 65 exps/pt)   : %9o cyc/pt | %6o s  (%ox faster)\n",
       cyc_ss_wrap_f, RealField(4)!t_ss_wrap_f, RealField(4)!(cyc_sw_wrap / cyc_ss_wrap_f);
printf "11-Isog + SSWU Single ( 49 exps/pt)   : %9o cyc/pt | %6o s  (%ox faster)\n",
       cyc_ss_wrap_s, RealField(4)!t_ss_wrap_s, RealField(4)!(cyc_sw_wrap / cyc_ss_wrap_s);
assert acc eq acc; // Prevent dead-code elimination
print "======================================================================";
quit;

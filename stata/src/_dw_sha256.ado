*! version 1.0 06DEC2026 cso-toolkit cso-toolkit@unicef.org
*! Author: João Pedro Azevedo

* _dw_sha256 -- the SHA-256 of a file, as R's digest and Python's hashlib give it.
*
* Internal (#334). Stata's -checksum- is a CRC, not SHA-256, so the sidecar's
* "sha256" key comes from the operating system's hasher, run by -_dw_shell-:
*
*     Windows   certutil -hashfile <file> SHA256
*     macOS     shasum -a 256 <file>
*     Linux     sha256sum <file>
*
* When the hasher cannot run (shell disabled, tool missing) a SHA-256 written
* in Mata takes over for files up to 1 MB. Stata and Mata have no bitwise
* operators, so it works through lookup tables and runs at about 14 s per MB:
* fine for a small file and as an independent check in the tests, too slow
* for data files.
*
*   _dw_sha256 using <file> [, nomata noos]
*
* Returns r(sha256) (64 lower-case hex digits, or empty) and r(method)
* ("os", "mata" or "none").
*
* $DW_TEST_FAILHASH (tests only): a file whose path contains this text
* cannot be hashed by any route, as if the hasher failed and the file were
* too large for Mata.

cap program drop _dw_sha256
program define _dw_sha256, rclass
    version 16
    syntax using/ [, NOMATA NOOS]

    confirm file `"`using'"'
    local f = subinstr(`"`using'"', "\", "/", .)
    local sha ""
    local method "none"
    if `"$DW_TEST_FAILHASH"' != "" & strpos(`"`f'"', `"$DW_TEST_FAILHASH"') {
        return local sha256 ""
        return local method "none"
        exit
    }

    if "`noos'" == "" {
        if c(os) == "Windows" local c `"certutil -hashfile "`f'" SHA256"'
        else if c(os) == "MacOSX" local c `"shasum -a 256 "`f'""'
        else local c `"sha256sum "`f'""'
        quietly _dw_shell, cmd(`c')
        if r(ok) == 1 {
            local n = r(n)
            forvalues i = 1/`n' {
                * certutil prints the hash on a line of its own (older builds
                * put spaces between the bytes); shasum and sha256sum print
                * "<hash>  <file>". A localised label never starts with 64 hex
                * digits, so the first line that does is the hash.
                local l = lower(subinstr(`"`r(out`i')'"', " ", "", .))
                if ustrregexm(`"`l'"', "^[0-9a-f]{64}") {
                    local sha = substr(`"`l'"', 1, 64)
                    local method "os"
                    continue, break
                }
            }
        }
    }

    if "`sha'" == "" & "`nomata'" == "" {
        quietly checksum `"`f'"'
        if r(filelen) <= 1048576 {
            mata: st_local("sha", _dw_sha_file(st_local("f")))
            local method "mata"
        }
    }

    return local sha256 "`sha'"
    return local method "`method'"
end

capture mata: mata drop _dw_sha_file()
capture mata: mata drop _dw_sha_bytes()
capture mata: mata drop _dw_sha_block()
capture mata: mata drop _dw_sha_tables()
capture mata: mata drop _dw_sha_hex()

mata:

/* XOR (column 1) and AND (column 2) of two bytes a, b at row a*256 + b + 1. */
real matrix _dw_sha_tables()
{
    real colvector a, b, x, y
    real scalar k
    a = floor((0::65535) :/ 256)
    b = mod((0::65535), 256)
    x = J(65536, 1, 0)
    y = J(65536, 1, 0)
    for (k = 0; k < 8; k++) {
        x = x + mod(floor(a :/ 2^k) + floor(b :/ 2^k), 2) :* 2^k
        y = y + (mod(floor(a :/ 2^k), 2) :* mod(floor(b :/ 2^k), 2)) :* 2^k
    }
    return((x, y))
}

string scalar _dw_sha_hex(real rowvector h)
{
    string scalar s, x
    real scalar i
    s = ""
    for (i = 1; i <= 8; i++) {
        x = inbase(16, h[i])
        s = s + (8 - strlen(x)) * "0" + x
    }
    return(s)
}

/* One 64-byte block. Words are doubles below 2^32; rotations are exact
   arithmetic; XOR and AND go byte by byte through the tables X and A. */
real rowvector _dw_sha_block(real rowvector hh, real rowvector blk,
                             real rowvector K, real colvector X, real colvector A)
{
    real rowvector w, W4
    real colvector r, B1, B2, B3
    real matrix B
    real scalar t, a, b, c, d, e, f, g, h, s0, s1, ch, mj, t1, t2, M, v

    M = 4294967296
    W4 = (16777216, 65536, 256, 1)
    w = J(1, 64, 0)
    for (t = 1; t <= 16; t++) w[t] = W4 * blk[(4*t-3)..(4*t)]'
    for (t = 17; t <= 64; t++) {
        v = w[t-15]
        r = (floor(v / 128) + mod(v, 128) * 33554432) \ (floor(v / 262144) + mod(v, 262144) * 16384) \ floor(v / 8)
        B = mod(floor((r * J(1, 4, 1)) :/ W4), 256)
        s0 = W4 * X[X[B[1,.]' :* 256 :+ B[2,.]' :+ 1] :* 256 :+ B[3,.]' :+ 1]
        v = w[t-2]
        r = (floor(v / 131072) + mod(v, 131072) * 32768) \ (floor(v / 524288) + mod(v, 524288) * 8192) \ floor(v / 1024)
        B = mod(floor((r * J(1, 4, 1)) :/ W4), 256)
        s1 = W4 * X[X[B[1,.]' :* 256 :+ B[2,.]' :+ 1] :* 256 :+ B[3,.]' :+ 1]
        w[t] = mod(w[t-16] + s0 + w[t-7] + s1, M)
    }
    a = hh[1]; b = hh[2]; c = hh[3]; d = hh[4]; e = hh[5]; f = hh[6]; g = hh[7]; h = hh[8]
    for (t = 1; t <= 64; t++) {
        r = (floor(e / 64) + mod(e, 64) * 67108864) \ (floor(e / 2048) + mod(e, 2048) * 2097152) \ (floor(e / 33554432) + mod(e, 33554432) * 128)
        B = mod(floor((r * J(1, 4, 1)) :/ W4), 256)
        s1 = W4 * X[X[B[1,.]' :* 256 :+ B[2,.]' :+ 1] :* 256 :+ B[3,.]' :+ 1]
        B1 = mod(floor(e :/ W4), 256)'; B2 = mod(floor(f :/ W4), 256)'; B3 = mod(floor(g :/ W4), 256)'
        ch = W4 * X[A[B1 :* 256 :+ B2 :+ 1] :* 256 :+ A[(255 :- B1) :* 256 :+ B3 :+ 1] :+ 1]
        t1 = mod(h + s1 + ch + K[t] + w[t], M)
        r = (floor(a / 4) + mod(a, 4) * 1073741824) \ (floor(a / 8192) + mod(a, 8192) * 524288) \ (floor(a / 4194304) + mod(a, 4194304) * 1024)
        B = mod(floor((r * J(1, 4, 1)) :/ W4), 256)
        s0 = W4 * X[X[B[1,.]' :* 256 :+ B[2,.]' :+ 1] :* 256 :+ B[3,.]' :+ 1]
        B1 = mod(floor(a :/ W4), 256)'; B2 = mod(floor(b :/ W4), 256)'; B3 = mod(floor(c :/ W4), 256)'
        mj = W4 * X[X[A[B1 :* 256 :+ B2 :+ 1] :* 256 :+ A[B1 :* 256 :+ B3 :+ 1] :+ 1] :* 256 :+ A[B2 :* 256 :+ B3 :+ 1] :+ 1]
        t2 = mod(s0 + mj, M)
        h = g; g = f; f = e; e = mod(d + t1, M); d = c; c = b; b = a; a = mod(t1 + t2, M)
    }
    return(mod(hh + (a, b, c, d, e, f, g, h), M))
}

/* SHA-256 (FIPS 180-4) of a row of byte values. */
string scalar _dw_sha_bytes(real rowvector m)
{
    real rowvector hh, K, mm, len8
    real matrix T
    real scalar L, i
    T = _dw_sha_tables()
    K = (1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993, 2453635748, 2870763221,
         3624381080, 310598401, 607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580,
         3835390401, 4022224774, 264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986,
         2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711, 113926993, 338241895,
         666307205, 773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037,
         2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344,
         430227734, 506948616, 659060556, 883997877, 958139571, 1322822218, 1537002063, 1747873779,
         1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298)
    hh = (1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924, 528734635, 1541459225)
    L = cols(m)
    len8 = mod(floor((L * 8) :/ (256^7, 256^6, 256^5, 256^4, 256^3, 256^2, 256, 1)), 256)
    mm = (L ? m : J(1, 0, .)), 128, J(1, mod(55 - L, 64), 0), len8
    for (i = 1; i <= cols(mm); i = i + 64) hh = _dw_sha_block(hh, mm[i..(i+63)], K, T[., 1], T[., 2])
    return(_dw_sha_hex(hh))
}

string scalar _dw_sha_file(string scalar path)
{
    real scalar fh
    string scalar s, buf
    fh = fopen(path, "r")
    buf = ""
    while ((s = fread(fh, 1048576)) != J(0, 0, "")) buf = buf + s
    fclose(fh)
    return(_dw_sha_bytes(strlen(buf) ? ascii(buf) : J(1, 0, .)))
}

end

*! version 1.1 11DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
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
* When the hasher gives no hash (tool missing, or it fails on this file),
* Stata 17 and later ask the Java that ships with Stata
* (java.security.MessageDigest, through single-line -java:- calls, so this
* file still loads in Stata 16). Java reads the file in 1 MB pieces and has
* no size limit; its first call in a session takes a few seconds, later
* calls about one.
*
* When Java cannot run either (Stata 16, or Java not set up) a SHA-256 written
* in Mata takes over for files up to 1 MB. Stata and Mata have no bitwise
* operators, so each 32-bit word is kept as a number and as a row of 32
* bits: XOR is "not equal", AND a product, a rotation a column subscript.
* It runs at seconds per MB (about 10 s on a busy laptop, a quarter of the
* byte-table version it replaced): fine for a small file and as an
* independent check in the tests, too slow for data files.
*
*   _dw_sha256 using <file> [, noos nojava nomata as(<final name>)]
*
* Returns r(sha256) (64 lower-case hex digits, or empty) and r(method)
* ("os", "java", "mata" or "none").
*
* $DW_TEST_FAILHASH (tests only): a file whose path contains this text
* cannot be hashed by any route, as if the hasher and Java failed and the
* file were too large for Mata. as() gives the final name of a temporary file,
* for that text to be looked for in.

cap program drop _dw_sha256
program define _dw_sha256, rclass
    version 16
    syntax using/ [, NOMATA NOOS NOJAVA AS(string)]

    * A missing file or a folder is the caller's mistake: error 601. A
    * file that is there but cannot be opened or read (antivirus or a sync
    * client holds it) is not: every route below then leaves the hash
    * empty, and the caller decides what that means.
    mata: st_local("there", strofreal(_dw_sha_there(st_local("using"))))
    if !`there' {
        display as error `"file `using' not found"'
        exit 601
    }
    local f = subinstr(`"`using'"', "\", "/", .)
    * Only Stata knows its own "~": the operating system's hasher and Java
    * need the folder it stands for.
    if substr(`"`f'"', 1, 2) == "~/" {
        local here `"`c(pwd)'"'
        nobreak {
            capture quietly cd "~"
            if _rc == 0 {
                local home = subinstr(`"`c(pwd)'"', "\", "/", .)
                quietly cd `"`here'"'
                local tail = substr(`"`f'"', 2, .)
                local f `"`home'`tail'"'
            }
        }
    }
    local sha ""
    local method "none"
    if `"`as'"' == "" local as `"`f'"'
    local as = subinstr(`"`as'"', "\", "/", .)
    if `"$DW_TEST_FAILHASH"' != "" & strpos(`"`as'"', `"$DW_TEST_FAILHASH"') {
        return local sha256 ""
        return local method "none"
        exit
    }

    * The shell reads some characters of a path as its own: cmd expands
    * %NAME%, and sh expands $ and ` inside double quotes, so the hasher
    * could be given another file. Such a path skips the operating
    * system's hasher; Java and Mata take the path as it is.
    local shellsafe 1
    if c(os) == "Windows" & strpos(`"`f'"', "%") local shellsafe 0
    if c(os) != "Windows" & (strpos(`"`f'"', char(36)) | strpos(`"`f'"', char(96)) | strpos(`"`f'"', char(34))) local shellsafe 0

    if "`noos'" == "" & `shellsafe' {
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

    if "`sha'" == "" & "`nojava'" == "" & c(stata_version) >= 17 {
        * One line and no braces: Stata 16 has no -java:- and must still be
        * able to read this file. The path goes through sfi, never into the
        * code. A failure (no Java, file missing or held) leaves sha empty.
        local jsha ""
        capture java: java.security.MessageDigest _dwmd = java.security.MessageDigest.getInstance("SHA-256"); java.io.FileInputStream _dwin = new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("f")); byte[] _dwbuf = new byte[1048576]; int _dwn; while ((_dwn = _dwin.read(_dwbuf)) > 0) _dwmd.update(_dwbuf, 0, _dwn); _dwin.close(); StringBuilder _dwsb = new StringBuilder(); for (byte _dwb : _dwmd.digest()) _dwsb.append(String.format("%02x", _dwb)); com.stata.sfi.Macro.setLocal("jsha", _dwsb.toString());
        local jrc = _rc
        * After a read error the file would stay open: close it either way.
        capture java: _dwin.close();
        if `jrc' == 0 & ustrregexm("`jsha'", "^[0-9a-f]{64}$") {
            local sha "`jsha'"
            local method "java"
        }
    }

    if "`sha'" == "" & "`nomata'" == "" {
        * A file that cannot be opened or read leaves the hash empty, as it
        * does on the two routes above.
        capture quietly checksum `"`f'"'
        if _rc == 0 & r(filelen) <= 1048576 {
            capture mata: st_local("sha", _dw_sha_file(st_local("f")))
            if _rc local sha ""
            if "`sha'" != "" local method "mata"
        }
    }

    return local sha256 "`sha'"
    return local method "`method'"
end

capture mata: mata drop _dw_sha_there()
capture mata: mata drop _dw_sha_file()
capture mata: mata drop _dw_sha_finish()
capture mata: mata drop _dw_sha_blocks()
capture mata: mata drop _dw_sha_bits16()
capture mata: mata drop _dw_sha_init()
capture mata: mata drop _dw_sha_rot()
capture mata: mata drop _dw_sha_shr()

mata:

/* 1 when path names a file, 0 for a folder or nothing. fileexists() opens
   the file, so it answers 0 for one that another program holds for its
   own use; the folder's listing still shows that file. */
real scalar _dw_sha_there(string scalar path)
{
    string scalar d, b
    if (direxists(path)) return(0)
    if (fileexists(path)) return(1)
    pathsplit(path, d, b)
    if (b == "" | strpos(b, "*") | strpos(b, "?")) return(0)
    if (d == "") d = "."
    if (!direxists(d)) return(0)
    return(sum(strlower(dir(d, "files", b)) :== strlower(b)) > 0)
}

/* Column j of a bit row holds bit 32-j (most significant first). */

/* Source columns for a right rotation by n bits. */
real rowvector _dw_sha_rot(real scalar n)
{
    return(mod((0..31) :- n, 32) :+ 1)
}

/* Source columns for a right shift by n bits; column 33 is a zero column. */
real rowvector _dw_sha_shr(real scalar n)
{
    real rowvector j
    j = (1..32) :- n
    return(j :* (j :>= 1) + 33 :* (j :< 1))
}

/* Bits of 0..65535, most significant first: row v+1 holds the 16 bits of v.
   Reading bits from this table is several times faster than floor() and
   mod() on a vector. */
real matrix _dw_sha_bits16()
{
    real matrix B
    real scalar k
    B = J(65536, 16, 0)
    for (k = 1; k <= 16; k++) B[., k] = mod(floor((0::65535) :/ 2^(16-k)), 2)
    return(B)
}

/* Fold whole 64-byte blocks (a row of byte values) into the state hh.
   BT is _dw_sha_bits16(). */
real rowvector _dw_sha_blocks(real rowvector hh, real rowvector bytes, real matrix BT)
{
    real rowvector K, kw, ab, bb, eb, fb, gb, sbc, dfg
    real rowvector r2, r13, r22, r6, r11, r25, r7, r18, s3, r17, r19, s10
    real colvector P, z, x
    real matrix    W, S0, S1, B, KW
    real scalar    M, N, i, t, a, b, c, d, e, f, g, h, t1, t2, q

    M = 4294967296
    P = (2 :^ (31..0))'
    K = (1116352408, 1899447441, 3049323471, 3921009573,  961987163, 1508970993, 2453635748, 2870763221,
         3624381080,  310598401,  607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580,
         3835390401, 4022224774,  264347078,  604807628,  770255983, 1249150122, 1555081692, 1996064986,
         2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711,  113926993,  338241895,
          666307205,  773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037,
         2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909,  275423344,
          430227734,  506948616,  659060556,  883997877,  958139571, 1322822218, 1537002063, 1747873779,
         1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298)
    r2 = _dw_sha_rot(2);   r13 = _dw_sha_rot(13);  r22 = _dw_sha_rot(22)
    r6 = _dw_sha_rot(6);   r11 = _dw_sha_rot(11);  r25 = _dw_sha_rot(25)
    r7 = _dw_sha_rot(7);   r18 = _dw_sha_rot(18);  s3  = _dw_sha_shr(3)
    r17 = _dw_sha_rot(17); r19 = _dw_sha_rot(19);  s10 = _dw_sha_shr(10)

    N = cols(bytes) / 64
    if (N != floor(N) | N < 1) _error(3200, "bytes must be whole 64-byte blocks")

    /* Message schedule, all N blocks at once: W is N x 64. S0 and S1 hold
       sigma0 and sigma1 of each column of W. XOR of bits is "not equal". */
    W  = colshape(colshape(bytes, 4) * (16777216 \ 65536 \ 256 \ 1), 16), J(N, 48, 0)
    S0 = J(N, 64, 0)
    S1 = J(N, 64, 0)
    z  = J(N, 1, 0)
    for (t = 1; t <= 64; t++) {
        if (t > 16) W[., t] = mod(W[., t-16] + S0[., t-15] + W[., t-7] + S1[., t-2], M)
        if (t <= 62) {
            x = floor(W[., t] :/ 65536)
            B = BT[x :+ 1, .], BT[W[., t] - 65536 :* x :+ 1, .], z
            S0[., t] = ((B[., r7]  :!= B[., r18]) :!= B[., s3])  * P
            S1[., t] = ((B[., r17] :!= B[., r19]) :!= B[., s10]) * P
        }
    }
    KW = W :+ K

    /* Compression, block by block. Each working word is kept as a number
       and, where a bitwise function reads it, as a row of 32 bits.
         Ch(e,f,g)  = g + e*(f-g)          bit by bit
         Maj(a,b,c) = (a+b+c >= 2)         bit by bit
       sbc is b+c and dfg is f-g, carried over from the round before. */
    for (i = 1; i <= N; i++) {
        kw = KW[i, .]
        a = hh[1]; b = hh[2]; c = hh[3]; d = hh[4]
        e = hh[5]; f = hh[6]; g = hh[7]; h = hh[8]
        q = floor(a / 65536); ab = BT[q + 1, .], BT[a - 65536 * q + 1, .]
        q = floor(b / 65536); bb = BT[q + 1, .], BT[b - 65536 * q + 1, .]
        q = floor(c / 65536); sbc = bb + (BT[q + 1, .], BT[c - 65536 * q + 1, .])
        q = floor(e / 65536); eb = BT[q + 1, .], BT[e - 65536 * q + 1, .]
        q = floor(f / 65536); fb = BT[q + 1, .], BT[f - 65536 * q + 1, .]
        q = floor(g / 65536); gb = BT[q + 1, .], BT[g - 65536 * q + 1, .]
        dfg = fb - gb
        for (t = 1; t <= 64; t++) {
            /* t1 = h + Sigma1(e) + Ch(e,f,g) + K + W;  t2 = Sigma0(a) + Maj(a,b,c) */
            t1 = h + kw[t] + (((eb[r6] :!= eb[r11]) :!= eb[r25]) + gb + eb :* dfg) * P
            t2 = (((ab[r2] :!= ab[r13]) :!= ab[r22]) + ((ab + sbc) :>= 2)) * P
            sbc = ab + bb
            dfg = eb - fb
            h = g; g = f; gb = fb; f = e; fb = eb
            e = mod(d + t1, M)
            q = floor(e / 65536); eb = BT[q + 1, .], BT[e - 65536 * q + 1, .]
            d = c; c = b; b = a; bb = ab
            a = mod(t1 + t2, M)
            q = floor(a / 65536); ab = BT[q + 1, .], BT[a - 65536 * q + 1, .]
        }
        hh = mod(hh + (a, b, c, d, e, f, g, h), M)
    }
    return(hh)
}

real rowvector _dw_sha_init()
{
    return((1779033703, 3144134277, 1013904242, 2773480762,
            1359893119, 2600822924,  528734635, 1541459225))
}

/* Pad the last partial block (rest: fewer than 64 byte values) of a message
   of L bytes in all, fold it in, and return the digest in hex. */
string scalar _dw_sha_finish(real rowvector hh, real rowvector rest, real scalar L, real matrix BT)
{
    real rowvector len8, tail, out
    string scalar  s, x
    real scalar    i

    len8 = mod(floor((L * 8) :/ (256 :^ (7..0))), 256)
    tail = (cols(rest) ? rest : J(1, 0, .)), 128, J(1, mod(55 - L, 64), 0), len8
    out  = _dw_sha_blocks(hh, tail, BT)
    s = ""
    for (i = 1; i <= 8; i++) {
        x = strlower(inbase(16, out[i]))
        s = s + (8 - strlen(x)) * "0" + x
    }
    return(s)
}

/* SHA-256 (FIPS 180-4) of a file, read in 1 MB chunks. "" when the file
   cannot be opened or a read fails; the file is closed either way. */
string scalar _dw_sha_file(string scalar path)
{
    real rowvector hh, b, rest
    real matrix    BT
    real scalar    fh, L, n, bad
    string scalar  s

    BT   = _dw_sha_bits16()
    hh   = _dw_sha_init()
    rest = J(1, 0, .)
    L    = 0
    bad  = 0
    fh   = _fopen(path, "r")
    if (fh < 0) return("")
    while (1) {
        s = _fread(fh, 1048576)
        if (fstatus(fh) < -1) {
            bad = 1
            break
        }
        if (s == J(0, 0, "")) break
        if (strlen(s) == 0) continue
        L = L + strlen(s)
        b = rest, ascii(s)
        n = 64 * floor(cols(b) / 64)
        if (n) hh = _dw_sha_blocks(hh, b[1..n], BT)
        rest = (cols(b) > n ? b[(n+1)..cols(b)] : J(1, 0, .))
    }
    fclose(fh)
    if (bad) return("")
    return(_dw_sha_finish(hh, rest, L, BT))
}

end

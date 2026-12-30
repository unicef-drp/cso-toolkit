*! version 1.7 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! v1.7: r(nvalues) tells an empty object from a record.
*! v1.6: without() takes several fields.
*! v1.5: a record that dw_use made is none, unless any is given.
*! v1.4: sameas() and without() compare two documents but for one field.
*! v1.3: under() lists the keys of an object.
*! v1.2: an array's value is its number of elements, so a caller can walk it.
*! v1.1: a string value holding a backquote no longer stops the reader.
*! Author: João Pedro Azevedo

* _dw_json -- read values from a JSON file (a sidecar), without Python.
*
* Internal (#334). Stata 17 has no JSON reader, so this one is written in
* Mata: a recursive-descent parser for RFC 8259 JSON that flattens the
* document into path keys,
*
*     sha256                 a top-level key
*     takeover.overrode[2]   the second element of an array in an object
*     inputs[1].path         a key of the first object in an array
*
* (arrays count from 1). Strings are decoded: \" \\ \/ \b \f \n \r \t and
* \uXXXX, surrogate pairs included, become UTF-8. A file that is not valid
* JSON, is not UTF-8, or starts with a byte-order mark reads as invalid, as
* Python's json.load() with encoding "utf-8" rejects it.
*
*   _dw_json using <file> , [keys(<key> [<key> ...]) under(<key>)
*                            sameas(<file>) without(<key> [<key> ...]) any]
*
* Returns r(ok) (1 when the file parsed), r(top) (the type of the document),
* r(nvalues) (how many values it holds, those inside others too) and, for the i-th requested key, r(t<i>) (its type: string, number, true,
* false, null, object, array; empty when absent) and r(v<i>) (a string's
* decoded value, a number's text, true or false, an array's number of
* elements; empty otherwise).
* r(nkeys) is the number of keys requested. under() names an object: r(under)
* lists the names in it, in byte order. sameas() names another file: r(same)
* is 1 when both are objects, at least one has a field of without(), and all
* the rest is the same, in any order.
*
* A record (<file>.provenance.json) that dw_use made for a file that had none
* (its record_origin is "read") says nothing of who saved the file, so it is
* none for every caller: r(ok) is 0, r(top) is "read" and no key is found. The
* option any reads it as any other file.
*
* The Mata functions below are private to this file (Mata defined in an
* ado-file is local to it), so other commands read JSON through
* -_dw_json-. Inside, _dw_json_read(file) flattens the whole document into
* an asarray (key -> (type, value)), with "" -> ("invalid", "") when the
* file does not parse.

cap program drop _dw_json
program define _dw_json, rclass
    version 16
    syntax using/ [, Keys(string) UNDER(string) SAMEas(string) WITHOUT(string) ANY]

    confirm file `"`using'"'
    * Mata leaves the results in locals (__ok, __top, __n, __t<i>, __v<i>):
    * r() set from Mata would be replaced when this rclass program returns.
    if `"`sameas'"' != "" {
        confirm file `"`sameas'"'
        mata: st_local("__same", strofreal(_dw_json_same(st_local("using"), st_local("sameas"), st_local("without"))))
        return scalar same = `__same'
    }
    mata: _dw_json_publish(st_local("using"), tokens(st_local("keys")), st_local("under"), st_local("any") != "")
    if "`under'" != "" return local under `"`macval(__under)'"'
    return scalar ok = `__ok'
    return scalar nvalues = `__nv'
    return local top "`__top'"
    return scalar nkeys = `__n'
    forvalues i = 1/`__n' {
        return local t`i' "`__t`i''"
        * macval(): a value holding a backquote is returned as it is, not expanded.
        return local v`i' `"`macval(__v`i')'"'
    }
end

capture mata: mata drop _dw_json_publish()
capture mata: mata drop _dw_json_inner()
capture mata: mata drop _dw_json_same()
capture mata: mata drop _dw_json_but()
capture mata: mata drop _dw_json_read()
capture mata: mata drop _dw_json_parse()
capture mata: mata drop _dw_json_value()
capture mata: mata drop _dw_json_string()
capture mata: mata drop _dw_json_ws()

mata:

/* Skip JSON whitespace (space, tab, LF, CR) from position i. */
void _dw_json_ws(string scalar s, real scalar i)
{
    string scalar c
    while (i <= strlen(s)) {
        c = substr(s, i, 1)
        if (c != " " & c != char(9) & c != char(10) & c != char(13)) return
        i++
    }
}

/* A string starting at the quote at i; on success i is past the closing
   quote and the decoded bytes are in out. Returns 1/0. */
real scalar _dw_json_string(string scalar s, real scalar i, string scalar out)
{
    string scalar c, e, h
    real scalar n, cp, lo, j, k
    n = strlen(s)
    out = ""
    i++
    while (i <= n) {
        /* copy a run of plain bytes at once */
        j = i
        while (j <= n) {
            k = ascii(substr(s, j, 1))
            if (k == 34 | k == 92 | k < 32) break
            j++
        }
        if (j > i) out = out + substr(s, i, j - i)
        i = j
        if (i > n) return(0)
        c = substr(s, i, 1)
        if (c == `"""') {
            i++
            return(1)
        }
        if (ascii(c) < 32) return(0)             /* raw control character */
        /* a backslash escape */
        if (i + 1 > n) return(0)
        e = substr(s, i + 1, 1)
        if      (e == `"""') out = out + `"""'
        else if (e == "\") out = out + "\"
        else if (e == "/")  out = out + "/"
        else if (e == "b")  out = out + char(8)
        else if (e == "f")  out = out + char(12)
        else if (e == "n")  out = out + char(10)
        else if (e == "r")  out = out + char(13)
        else if (e == "t")  out = out + char(9)
        else if (e == "u") {
            h = substr(s, i + 2, 4)
            if (!ustrregexm(h, "^[0-9a-fA-F]{4}$")) return(0)
            cp = 0
            for (k = 1; k <= 4; k++) cp = cp * 16 + strpos("0123456789abcdef", strlower(substr(h, k, 1))) - 1
            i = i + 4
            if (cp >= 55296 & cp <= 56319) {      /* high surrogate: a low one must follow */
                h = substr(s, i + 2, 6)
                if (!ustrregexm(h, "^\\[uU][dD][c-fC-F][0-9a-fA-F]{2}$")) return(0)
                lo = 0
                for (k = 3; k <= 6; k++) lo = lo * 16 + strpos("0123456789abcdef", strlower(substr(h, k, 1))) - 1
                cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                i = i + 6
            }
            else if (cp >= 56320 & cp <= 57343) return(0)
            out = out + uchar(cp)
        }
        else return(0)
        i = i + 2
    }
    return(0)
}

/* The value at i, stored under path in A. Returns 1/0. */
real scalar _dw_json_value(string scalar s, real scalar i, string scalar path, transmorphic A)
{
    string scalar c, key, v, num
    real scalar n, k, j
    n = strlen(s)
    _dw_json_ws(s, i)
    if (i > n) return(0)
    c = substr(s, i, 1)
    if (c == "{") {
        asarray(A, path, ("object", ""))
        i++
        _dw_json_ws(s, i)
        if (substr(s, i, 1) == "}") {
            i++
            return(1)
        }
        while (1) {
            _dw_json_ws(s, i)
            if (substr(s, i, 1) != `"""') return(0)
            if (!_dw_json_string(s, i, key)) return(0)
            _dw_json_ws(s, i)
            if (substr(s, i, 1) != ":") return(0)
            i++
            if (!_dw_json_value(s, i, (path == "" ? key : path + "." + key), A)) return(0)
            _dw_json_ws(s, i)
            c = substr(s, i, 1)
            i++
            if (c == "}") return(1)
            if (c != ",") return(0)
        }
    }
    if (c == "[") {
        asarray(A, path, ("array", "0"))
        i++
        _dw_json_ws(s, i)
        if (substr(s, i, 1) == "]") {
            i++
            return(1)
        }
        k = 0
        while (1) {
            k++
            if (!_dw_json_value(s, i, path + "[" + strofreal(k) + "]", A)) return(0)
            _dw_json_ws(s, i)
            c = substr(s, i, 1)
            i++
            if (c == "]") {
                asarray(A, path, ("array", strofreal(k)))
                return(1)
            }
            if (c != ",") return(0)
        }
    }
    if (c == `"""') {
        if (!_dw_json_string(s, i, v)) return(0)
        asarray(A, path, ("string", v))
        return(1)
    }
    if (substr(s, i, 4) == "true") {
        asarray(A, path, ("true", "true"))
        i = i + 4
        return(1)
    }
    if (substr(s, i, 5) == "false") {
        asarray(A, path, ("false", "false"))
        i = i + 5
        return(1)
    }
    if (substr(s, i, 4) == "null") {
        asarray(A, path, ("null", ""))
        i = i + 4
        return(1)
    }
    /* a number: take the run of number characters, then check its form */
    j = i
    while (j <= n & strpos("+-0123456789.eE", substr(s, j, 1))) j++
    num = substr(s, i, j - i)
    if (!ustrregexm(num, "^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$")) return(0)
    asarray(A, path, ("number", num))
    i = j
    return(1)
}

/* Parse a document: the asarray of path -> (type, value); "" holds the
   document's own type, or "invalid". */
transmorphic _dw_json_parse(string scalar s)
{
    transmorphic A
    real scalar i
    A = asarray_create()
    asarray_notfound(A, ("", ""))
    i = 1
    if (substr(s, 1, 3) == char(239) + char(187) + char(191) | ustrinvalidcnt(s) > 0 |
        !_dw_json_value(s, i, "", A)) {
        A = asarray_create()
        asarray_notfound(A, ("", ""))
        asarray(A, "", ("invalid", ""))
        return(A)
    }
    _dw_json_ws(s, i)
    if (i <= strlen(s)) {                          /* trailing text */
        A = asarray_create()
        asarray_notfound(A, ("", ""))
        asarray(A, "", ("invalid", ""))
    }
    return(A)
}

transmorphic _dw_json_read(string scalar path)
{
    real scalar fh
    string scalar s, buf
    fh = fopen(path, "r")
    buf = ""
    while ((s = fread(fh, 1048576)) != J(0, 0, "")) buf = buf + s
    fclose(fh)
    return(_dw_json_parse(buf))
}

/* 1 when rest, a path below under, goes through an object or an array. */
real scalar _dw_json_inner(transmorphic A, string scalar under, string scalar rest)
{
    real scalar i
    string scalar c
    for (i = 2; i <= strlen(rest); i++) {
        c = substr(rest, i, 1)
        if (c != "." & c != "[") continue
        if (anyof(("object", "array"), asarray(A, under + "." + substr(rest, 1, i - 1))[1])) return(1)
    }
    return(0)
}

/* The paths of a document but those of one field of it. */
string colvector _dw_json_but(transmorphic A, string scalar keys)
{
    string colvector k
    string rowvector w
    string scalar key
    real scalar i
    k = asarray_keys(A)
    w = tokens(keys)
    for (i = 1; i <= cols(w); i++) {
        key = w[i]
        k = select(k, k :!= key :& substr(k, 1, strlen(key) + 1) :!= key + "." :& substr(k, 1, strlen(key) + 1) :!= key + "[")
    }
    return(k)
}

/* 1 when two documents say the same but for fields of which one of them has some. */
real scalar _dw_json_same(string scalar f1, string scalar f2, string scalar key)
{
    transmorphic A, B
    string colvector ka, kb
    real scalar i
    A = _dw_json_read(f1)
    B = _dw_json_read(f2)
    if (asarray(A, "")[1] != "object" | asarray(B, "")[1] != "object") return(0)
    ka = _dw_json_but(A, key)
    kb = _dw_json_but(B, key)
    if (rows(ka) == asarray_elements(A) & rows(kb) == asarray_elements(B)) return(0)
    if (rows(ka) != rows(kb)) return(0)
    for (i = 1; i <= rows(ka); i++) {
        if (!asarray_contains(B, ka[i])) return(0)
        if (asarray(A, ka[i]) != asarray(B, ka[i])) return(0)
    }
    return(1)
}

void _dw_json_publish(string scalar path, string rowvector keys, string scalar under, real scalar any)
{
    transmorphic A
    string rowvector tv
    string colvector all
    string scalar rest, out
    real scalar k, ok
    A = _dw_json_read(path)
    tv = asarray(A, "")
    if (!any & tv[1] == "object" & strlower(substr(path, -16, 16)) == ".provenance.json") {
        if (asarray(A, "record_origin") == ("string", "read")) {
            A = asarray_create("string", 1)
            asarray_notfound(A, ("", ""))
            tv = ("read", "")
            asarray(A, "", tv)
        }
    }
    st_local("__ok", strofreal(tv[1] != "invalid" & tv[1] != "read"))
    st_local("__top", tv[1])
    st_local("__nv", strofreal(max((0, asarray_elements(A) - 1))))
    st_local("__n", strofreal(cols(keys)))
    ok = (tv[1] != "invalid" & tv[1] != "read")
    for (k = 1; k <= cols(keys); k++) {
        tv = (ok ? asarray(A, keys[k]) : ("", ""))
        st_local("__t" + strofreal(k), tv[1])
        st_local("__v" + strofreal(k), tv[2])
    }
    if (under == "" | !ok) return
    /* A key of the object, not of something inside one of its values. */
    all = sort(asarray_keys(A), 1)
    out = ""
    for (k = 1; k <= rows(all); k++) {
        if (substr(all[k], 1, strlen(under) + 1) != under + ".") continue
        rest = substr(all[k], strlen(under) + 2, .)
        if (_dw_json_inner(A, under, rest)) continue
        out = out + (out == "" ? "" : " ") + char(34) + rest + char(34)
    }
    st_local("__under", out)
}

end

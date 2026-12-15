#!/usr/bin/env nix-shell
#!nix-shell -i fish -p sd ripgrep nixfmt jq

set getPackages (status dirname)/getPackages.nix

if test (count $argv) -lt 1
    echo "argument(s) required"
    return 1
end
set attrs $argv

alias echonl="printf '%s\n'"
function error
    echo (set_color red)error:(set_color normal) $argv >&2
end
function info
    echo (set_color yellow)info:(set_color normal) $argv >&2
end

set pnameVersionRegex (
    {
        # create one big capture group
        echo '('
        # starts with { (the { directly after mkDerivation)
        echo '\{'
        {
            echo '('
            # either two separate definitions for pname and version
            # this works because there can't be any duplicate attrnames in nix
            {
                echo '('
                # any number of commented out lines
                echo '(\s*#.*\n)*'
                echo '\s*'
                {
                    echo '('
                    echo '(pname|version) = .*'
                    echo '|'
                    # inherit from
                    echo 'inherit'
                    # not finalAttrs (without lookahead)
                    echo '( \((.{1,9}|.{11,}|([^f]|.[^i]|.{2}[^n]|.{3}[^a]|.{4}[^l]|.{5}[^A]|.{6}[^t]|.{7}[^t]|.{8}[^r]|.{9}[^s]).*)\))?'
                    # any number of preceding inherited attributes
                    echo '(\s+[a-zA-Z0-9_-]+)*'
                    # maches pname or version
                    echo '\s+(pname|version)'
                    # any number of succeeding inherited attributes
                    echo '(\s+[a-zA-Z0-9_-]+)*'
                    echo '\s*'
                    echo ')'
                }
                # match comments after the ;
                echo ';( #.*)?\n'
                echo '){2}'
            }
            echo '|'
            # or one inherit defining both pname and version
            {
                # inherit from
                echo '\s*inherit'
                # not finalAttrs (without lookahead)
                echo '( \((.{1,9}|.{11,}|([^f]|.[^i]|.{2}[^n]|.{3}[^a]|.{4}[^l]|.{5}[^A]|.{6}[^t]|.{7}[^t]|.{8}[^r]|.{9}[^s]).*)\))?'
                # any number of preceding inherited attributes
                echo '(\s+[a-zA-Z0-9_-]+)*'
                {
                    echo '('
                    echo '\s+(pname|version)'
                    # any number of succeeding inherited attributes
                    echo '(\s+[a-zA-Z0-9_-]+)*'
                    echo '){2}'
                }
                # match comments after the ;
                echo ';( #.*)?\n'
            }
            echo ')'
        }
        echo ')'
    } | string join ""
)

info pnameVersionRegex is "'"$pnameVersionRegex"'"

# tests whether the pnameVersionRegex only has one match
# we can't automate packages where this isn't the case
function pnameVersionRegexWorksFor
    set pos (echo $argv[1] | jq '.name' -r)
    if test "$(rg -U $pnameVersionRegex $pos --count)" != 1
        error pnameVersionRegex doesn\'t work for $pos
        return 1
    end
end

# tries to build the normal package and fails if it doesn't build
function build
    set name $argv[1]

    info building $name
    if ! nix build -f. $name --no-link --quiet --timeout 600 2>/dev/null
        error "$name doesn't build (or timeouted after 10m)"
        return 1
    end
    nix build -f. $name --print-out-paths --no-link --quiet 2>/dev/null
end

# tries to build the package with the given attributes and fails if it doesn't build
function buildOverridden
    set name $argv[1]

    info building $name with $attrs
    if ! nix build --impure --expr "with import ./. {}; $name.overrideAttrs { $(echo $attrs" = true;") }" --no-link --quiet --timeout 600 2>/dev/null
        error "$name doesn't build with $(echo $attrs) (or timeouted after 10m)"
        return 1
    end
    nix build --impure --expr "with import ./. {}; $name.overrideAttrs { $(echo $attrs" = true;") }" --print-out-paths --no-link --quiet 2>/dev/null
end

# builds package with and without the given attributes and checks whether they are the same
function caHashDoesntChangeFor
    set name $argv[1]

    set normal (build $name) || return 1
    set overridden (buildOverridden $name) || return 1

    # try to make them both content addressed
    info making $normal content-addressed
    if ! nix store make-content-addressed $normal 2>/dev/null
        error "$name: couldn't make content addressed"
        return 1
    end
    set canormal (nix store make-content-addressed $normal --json | jq .rewrites[] -r | sort)

    info making $overridden content-addressed
    if ! nix store make-content-addressed $overridden 2>/dev/null
        error "$name with $(echo $attrs): couldn't make content addressed"
        return 1
    end
    set caoverridden (nix store make-content-addressed $overridden --json | jq .rewrites[] -r | sort)

    if test (echo $canormal) != (echo $caoverridden)
        error "$name: ca hash changes"
        return 1
    end
end

# runs caHashDoesntChangeFor on all attrnames for a given pkg
function caHashesDontChangeFor
    set names (echo $argv[1] | jq '.value[]' -r)
    for name in $names
        if ! caHashDoesntChangeFor $name
            return 1
        end
    end
end

info getting packages
set packages (nix eval --impure --expr "import $getPackages { attrs = [$(echo '"'$attrs'"')]; }" --json | jq -c '.[]')

info checking (count $packages) packages

set changeablePackagePaths
for pkg in $packages
    if pnameVersionRegexWorksFor $pkg
        if caHashesDontChangeFor $pkg
            set pos (echo $pkg | jq '.name' -r)
            set changeablePackagePaths $changeablePackagePaths $pos
            echo (set_color green)yayy:(set_color normal) CA hash doesn\'t change for $pkg >&2
        end
    end
end

for pos in $changeablePackagePaths
    info enabling $attrs for $pos
    sd -A $pnameVersionRegex "\${1}$(echo $attrs" = true;")\n" $pos
    # remove cases of explicitly setting the attribute to false
    for attr in $attrs
        sd -A "(# .*\n\s*)*$attr = false;( # .*)?" "" $pos
    end
    nixfmt $pos
end

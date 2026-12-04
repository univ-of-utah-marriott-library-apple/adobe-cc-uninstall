#!/bin/bash
#
# Adobe Installer SAP Code Inspector
#
# Version: 1.5.2
# Revised: 2026.12.04
#
# Prompts for an Adobe installer package, expands it into a temporary
# directory, and displays metadata for primary product entries in optionXML.xml.
#
# The temporary directory is removed on exit unless --debug is specified.
# A retained expanded directory can be inspected again with --reuse.
# No installation is performed.
#
# Expanding the package may require substantial temporary disk space.
#
# Requirements: macOS with pkgutil and /usr/bin/xmllint. 
#
# Usage: bash adobe_get_sap_codes.sh [--debug | --reuse <expanded-directory>]
#
# Copyright (c) 2026 University of Utah, Marriott Library, Client Platform Services.
# All Rights Reserved.
#
# Permission to use, copy, modify, and distribute this software and
# its documentation for any purpose and without fee is hereby granted,
# provided that the above copyright notice appears in all copies and
# that both that copyright notice and this permission notice appear
# in supporting documentation, and that the name of The University
# of Utah not be used in advertising or publicity pertaining to
# distribution of the software without specific, written prior
# permission. This software is supplied as is without expressed or
# implied warranties of any kind.

debug=0
reuse_dir=""
tmp_dir=""
search_results=""

cleanup() {
    exit_status=$?
    if [ -n "$search_results" ] && ! rm -f "$search_results"; then
        printf '\nCould not remove temporary search file: %s\n' "$search_results" >&2
        exit_status=1
    fi
    printf '\nTemporary workspace summary\n'
    if [ -n "$reuse_dir" ]; then
        printf 'Expanded package: %s\nCleanup: Not removed (reused directory).\n' "$expanded_dir"
    elif [ "$debug" -eq 1 ]; then
        printf 'Workspace: %s\nCleanup: Retained (debug mode).\n' "$tmp_dir"
    else
        printf 'Workspace: %s\n' "$tmp_dir"
        if rm -rf "$tmp_dir" && [ ! -e "$tmp_dir" ]; then
            printf 'Cleanup: Removed.\n'
        else
            printf 'Cleanup: Failed; workspace may remain.\n' >&2
            exit_status=1
        fi
    fi
    exit "$exit_status"
}
while [ "$#" -gt 0 ]; do
    case "$1" in
        --debug) debug=1; shift ;;
        --reuse)
            if [ "$#" -lt 2 ] || [ -z "$2" ]; then
                printf 'Usage: bash %s [--debug | --reuse <expanded-directory>]\n' "$0" >&2
                exit 1
            fi
            reuse_dir=$2
            shift 2
            ;;
        --help|-h)
            printf 'Usage: bash %s [--debug | --reuse <expanded-directory>]\n' "$0"
            printf '  --debug  Keep the expanded package and print its path.\n'
            printf '  --reuse  Inspect an existing expanded directory without expanding again.\n'
            exit 0
            ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; exit 1 ;;
    esac
done

if [ "$debug" -eq 1 ] && [ -n "$reuse_dir" ]; then
    printf '%s\n' '--debug and --reuse cannot be combined; reused directories are never removed.' >&2
    exit 1
fi

if [ -n "$reuse_dir" ]; then
    if [ ! -d "$reuse_dir" ]; then
        printf 'Expanded directory not found: %s\n' "$reuse_dir" >&2
        exit 1
    fi
    expanded_dir=${reuse_dir%/}
    [ -n "$expanded_dir" ] || expanded_dir=/
    printf 'Reusing expanded package: %s\n' "$expanded_dir"
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
else
    IFS= read -r -p 'Path to Adobe installer .pkg: ' package_path

    # Handle quoted paths or Finder's backslash-escaped paths without eval.
    if [[ "$package_path" == \"*\" || "$package_path" == \'*\' ]]; then
        package_path=${package_path:1:${#package_path}-2}
    elif [ ! -e "$package_path" ]; then
        unescaped_path=""
        while [ -n "$package_path" ]; do
            char=${package_path:0:1}
            package_path=${package_path:1}
            if [ "$char" = "\\" ] && [ -n "$package_path" ]; then
                char=${package_path:0:1}
                package_path=${package_path:1}
            fi
            unescaped_path="${unescaped_path}${char}"
        done
        package_path=$unescaped_path
    fi

    if [[ ! -e "$package_path" || "$package_path" != *.pkg ]]; then
        printf 'Package not found or not a .pkg: %s\n' "$package_path" >&2
        exit 1
    fi

    tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/adobe-sap.XXXXXXXX") || exit 1
    expanded_dir="$tmp_dir/expanded"
    trap cleanup EXIT
    if [ "$debug" -eq 1 ]; then
        printf 'Debug workspace: %s\n' "$tmp_dir"
        printf 'Reuse expanded package with: bash "%s" --reuse "%s"\n' "$0" "$expanded_dir"
    fi
    trap 'exit 130' INT
    trap 'exit 143' TERM

    printf 'Expanding package; this may take a while...\n'
    if ! pkgutil --expand-full "$package_path" "$expanded_dir"; then
        printf 'Could not expand the installer package.\n' >&2
        exit 1
    fi
fi

found_xml=0
found_code=0
parse_error=0
search_results=$(mktemp "${TMPDIR:-/tmp}/adobe-sap-search.XXXXXXXX") || exit 1
if ! find "$expanded_dir" -type f -name 'optionXML.xml' -print0 > "$search_results"; then
    printf 'Could not search the expanded package; results may be incomplete.\n' >&2
    exit 1
fi
while IFS= read -r -d '' xml_file; do
    found_xml=1
    count=$(/usr/bin/xmllint --xpath 'count(//*[local-name()="HDMedia"][*[local-name()="MediaType" and normalize-space(.)="Product"]])' "$xml_file" 2>/dev/null) || {
        printf 'Could not parse XML: %s\n' "${xml_file#"$expanded_dir/"}" >&2
        parse_error=1
        continue
    }
    index=1
    while [ "$index" -le "$count" ]; do
        code=$(/usr/bin/xmllint --xpath "normalize-space((//*[local-name()='HDMedia'][*[local-name()='MediaType' and normalize-space(.)='Product']])[$index]/*[local-name()='SAPCode'])" "$xml_file" 2>/dev/null)
        if [[ "$code" =~ [^[:space:]] ]]; then
            if [ "$found_code" -eq 0 ]; then
                printf '\nPrimary product details\n\n'
            fi
            product_xpath="(//*[local-name()='HDMedia'][*[local-name()='MediaType' and normalize-space(.)='Product']])[$index]"
            media_leid=$(/usr/bin/xmllint --xpath "normalize-space($product_xpath/*[local-name()='mediaLEID'])" "$xml_file" 2>/dev/null)
            base_version=$(/usr/bin/xmllint --xpath "normalize-space($product_xpath/*[local-name()='baseVersion'])" "$xml_file" 2>/dev/null)
            product_version=$(/usr/bin/xmllint --xpath "normalize-space($product_xpath/*[local-name()='productVersion'])" "$xml_file" 2>/dev/null)
            media_type=$(/usr/bin/xmllint --xpath "normalize-space($product_xpath/*[local-name()='MediaType'])" "$xml_file" 2>/dev/null)
            printf 'SAPCode:        %s\nmediaLEID:      %s\nbaseVersion:    %s\nproductVersion: %s\nMediaType:      %s\n\n' "$code" "$media_leid" "$base_version" "$product_version" "$media_type"
            found_code=1
        fi
        index=$((index + 1))
    done
done < "$search_results"

if [ "$found_xml" -eq 0 ]; then
    printf 'No optionXML.xml files found in the package.\n' >&2
    exit 1
fi
if [ "$found_code" -eq 0 ]; then
    printf 'No primary product SAP codes found in the package.\n' >&2
    exit 1
fi
if [ "$parse_error" -ne 0 ]; then
    printf 'Some XML files could not be parsed; results may be incomplete.\n' >&2
    exit 1
fi

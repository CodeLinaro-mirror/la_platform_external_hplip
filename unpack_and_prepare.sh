#!/bin/sh

# This script is used to unpack a tarball from upstream, copy over just the
# specific files that are needed, and apply patches.  This is intended to be run
# from inside the external/hplip directory.

set -eu

# These two values (VER and SHA1) need to be updated to the new version in order
# to uprev this package.  OLD_VER should be updated to the current version (the
# value of VER before it was updated).  OLD_VER is used in this script to
# automatically update the versions in the Android.bp file.
VER=3.25.2
SHA1=9fb975ef6a7793c3d6de214cc51300d351b811f3
OLD_VER=3.22.6

SRC=https://sourceforge.net/projects/hplip/files/hplip/"$VER"/hplip-"$VER".tar.gz
FN=$(basename "$SRC")

wget "$SRC"
actual_sha1=$(sha1sum "$FN" | cut -d' ' -f1)
if [ "$actual_sha1" != "$SHA1" ]; then
  echo "sha1 does not match:"
  echo "Actual:   $actual_sha1"
  echo "Expected: $SHA1"
  rm -f "$FN"
  exit 1
fi

datetime=$(date +%y%m%d_%H%M%S)
src_dir=extracted_$datetime
mkdir "$src_dir"
echo "Unpacking..."
tar xfz "$FN" --directory "$src_dir"
rm -f "$FN"

echo "Syncing..."
rsync -ar "$src_dir"/*/prnt/hpps prnt/
rsync -ar --exclude=libImageProcessor*.so "$src_dir"/*/prnt/hpcups prnt/
rsync -ar "$src_dir"/*/common ./
rsync -ar "$src_dir"/*/io/hpmud io/

# Copy all of the PPD files to a local dir and make the following updates.
# If a printer declares RGB but uses 'cupsColorSpace 17' (RGBW), change that
# to 'cupsColorSpace 1' (RGB).  For these PPDs, ChromeOS ends up using
# 'cupsColorSpace 1', so this should do something similar.
# Save a copy of the unmodified and modified PPDs to make it easier to verify
# only the expected changes were made.
ppd_dir=ppds_$datetime
modified_ppd_dir=modified_ppds_$datetime

# Detect the unpacked directory dynamically (don't assume it matches hplip-$VER)
unpacked_dir=""
for d in "$src_dir"/*/; do
  if [ -d "$d" ]; then
    unpacked_dir="${d%/}"
    break
  fi
done
if [ -z "$unpacked_dir" ]; then
  echo "Error: Could not find unpacked directory in $src_dir"
  exit 1
fi

echo "Copying PPDs..."
mkdir "$ppd_dir"
mkdir "$modified_ppd_dir"
rsync -a -m --include="*/" --include="*.ppd.gz" --exclude="*" "$unpacked_dir/" "$ppd_dir/"
rsync -a -m --include="*/" --include="*.ppd.gz" --exclude="*" "$unpacked_dir/" "$modified_ppd_dir/"

echo "Decompressing PPDs..."
gunzip -r "$ppd_dir"
gunzip -r "$modified_ppd_dir"

echo "Modifying PPDs..."
# The address '/cupsColorSpace.*17\//' selects lines containing "cupsColorSpace.*17/".
# Inside the block, '/\*ColorModel.*RGB\//' further filters to lines also containing "*ColorModel.*RGB/".
# The substitution 's/(cupsColorSpace.*1)7\//\1\//g' replaces '17/' with '1/' after 'cupsColorSpace'.
# We group 'cupsColorSpace.*1' to avoid '\11' ambiguity in sed replacement.
find "$modified_ppd_dir" -type f -exec sed -i -E '/cupsColorSpace.*17\// { /\*ColorModel.*RGB\// s/(cupsColorSpace.*1)7\//\1\//g }' {} +

rm -rf "$src_dir"

for file in patches/*.patch; do
  echo "Applying $file..."
  git apply "$file"
done

sed -i s/$OLD_VER/$VER/g Android.bp

echo ""
echo "**** The only differences between $ppd_dir and $modified_ppd_dir should be the cupsColorSpace"
echo "**** The $modified_ppd_dir PPDs need to be gzip'd and uploaded"

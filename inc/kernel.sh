#!/bin/bash

build_kernel()
{
    # Limit errexit to the kernel stage. Never package a failed make.
    local -
    set -e
    local -a kernel_make=(make "CROSS_COMPILE=$CROSS_COMPILE" ARCH=arm)
    local -a tar_flags=()
    local link
    "${CROSS_COMPILE}gcc" --version
    if [[ -n ${SOURCE_DATE_EPOCH:-} ]]; then
        tar_flags=(--sort=name "--mtime=@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner)
    fi

    # do preparation steps
    echo "### Cloning linux kernel $kernel_branch"

    if [[ $kernel_branch == *linux* ]]; then
        kernel_dir="${cache_dir}/$kernel_branch";
        kernel_config="config/$kernel_branch.config";
    else
        kernel_dir="${cache_dir}/linux-$kernel_branch";
        kernel_config="config/linux-$kernel_branch.config";
    fi

    # generate output directory
    mkdir -p "${output_dir}"
    mkdir -p "${boot_dir}"

    if [ ! -d "${kernel_dir}" ]; then
        echo "### Kernel dir does not exist, cloning kernel"

        mkdir -p "${kernel_dir}"

        # git clone linux tree
        git clone --branch "$kernel_branch" --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux-stable.git "${kernel_dir}"
    else
        if [[ $CLEAN_KERNEL_SRC == on ]]; then
            echo "### Kernel dir does exist. Fetching and cleaning"

            cd "${kernel_dir}"

            git fetch --depth 1 origin "$kernel_branch"

            git checkout -f -q FETCH_HEAD
            git clean -qdf

            cd "${current_dir}"
        else
            echo "### Kernel dir does exist. --clean not provided"
            echo "### Reusing the prepared kernel tree"

        fi

    fi

    kernel_version=$(grab_version "${kernel_dir}");

    if [[ $kernel_version == 0 ]]; then
        exit_with_error "### Error cloning kernel"
    fi

    # copy config and dts
    echo "### Moving kernel config in place"

    if [[ ! -s $kernel_config ]]; then
        exit_with_error "Missing kernel configuration $kernel_config"
    fi

    cp "${kernel_config}" "${kernel_dir}"/.config
    
    if [ -d "${kernel_dir}"/arch/arm/boot/dts/marvell ]; then
    	dts_dir="marvell/"
    else
    	dts_dir=""
    fi
    
    cp dts/*.dts "${kernel_dir}"/arch/arm/boot/dts/"${dts_dir}"


    # cd into linux source
    cd "${kernel_dir}"

    if [[ ${ALLOW_KERNEL_SRC_CHANGES} == 'on' ]]; then
    	echo "### You can now adjust the kernel in ${kernel_dir}"
        read -r -p "### Press any key to continue..." -n1
    fi

    echo "### Starting make"

    if [[ $ALLOW_KERNEL_CONFIG_CHANGES == on ]]; then
        "${kernel_make[@]}" menuconfig
    else
        "${kernel_make[@]}" olddefconfig
    fi
    "${kernel_make[@]}" -j"${THREADS}" zImage
    "${kernel_make[@]}" -j"${THREADS}" "${dts_dir}"armada-375-wdmc-gen2.dtb
    cat arch/arm/boot/zImage arch/arm/boot/dts/"${dts_dir}"armada-375-wdmc-gen2.dtb > zImage_and_dtb
    # Keep 7.3's decompressor and appended DTB clear of the WD ramdisk at 15 MiB.
    # AUTO_ZRELADDR still places the decompressed Image at 0x8000.
    local load=0x00008000
    case "$kernel_version" in
        7.3.*) load=0x02008000 ;;
    esac
    mkimage -A arm -O linux -T kernel -C none -a "$load" -e "$load" -n 'WDMC-Gen2' -d zImage_and_dtb "${boot_dir}"/uImage-${kernel_version}
    rm zImage_and_dtb

    "${kernel_make[@]}" -j"${THREADS}" modules
    module_release=$(<include/config/kernel.release)
    case "$module_release" in
        "$kernel_version"|"$kernel_version+"|"$kernel_version-dirty") ;;
        *) exit_with_error "Unexpected module release $module_release" ;;
    esac
    # Only replace installed modules for this release. Preserve other build results.
    if [[ -d $output_dir/lib/modules/$module_release ]]; then
        rm -r -- "$output_dir/lib/modules/$module_release"
    fi
    "${kernel_make[@]}" -j"${THREADS}" INSTALL_MOD_PATH="${output_dir}" modules_install

    cd "${current_dir}"

    echo "### Copying new kernel config to output"
    cp "${kernel_dir}"/.config "${boot_dir}"/linux-${kernel_version}.config

    echo "### Adding default ramdisk to output"
    cp prebuilt/uRamdisk "${boot_dir}"

    # set permissions for later runnable files
    chmod 755 "${boot_dir}"/uRamdisk
    chmod 755 "${boot_dir}"/uImage-${kernel_version}

    cp "${boot_dir}"/uImage-${kernel_version} "${boot_dir}"/uImage

    echo "### Cleanup and tar results"
    cd "${output_dir}/lib/modules"
    for link in "$module_release/source" "$module_release/build"; do
        if [[ -L $link ]]; then
            rm -- "$link"
        fi
    done
    tar "${tar_flags[@]}" -czf "$output_dir/modules-$module_release.tar.gz" "$module_release"

    cd "${output_dir}"
    tar "${tar_flags[@]}" -czf "${output_dir}"/boot-${kernel_version}.tar.gz boot/uRamdisk boot/uImage-${kernel_version} boot/uImage boot/linux-${kernel_version}.config

    rm "${boot_dir}"/uImage

    cd "${current_dir}"

    # Skip local ownership changes and return to the requested build stages.
    if [[ $GHRUNNER == 'on' ]]; then
        return 0
    fi

    # fix permissions on folders for usability
    chown "root:sudo" "${cache_dir}"
    chown "root:sudo" "${cache_dir}"/*

    chown "root:sudo" "${output_dir}"
    chown -R "root:sudo" "${boot_dir}"
    chown "root:sudo" "${output_dir}"/lib

    chown "${current_user}:sudo" "$output_dir/modules-$module_release.tar.gz"
    chown "${current_user}:sudo" "${output_dir}"/boot-${kernel_version}.tar.gz

    chmod "g+rw" "${cache_dir}"
    chmod "g+rw" "${cache_dir}"/*
    chmod "g+rw" "${output_dir}"
    chmod -R "g+rw" "${boot_dir}"
    chmod "g+rw" "${output_dir}"/lib

}

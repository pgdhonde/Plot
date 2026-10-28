# ADR-010: the `printing` plugin downloads a prebuilt PDFium during the
# Windows build and does not check it. We pin the version and check every
# extracted file against hashes kept in this repo (pdfium-win-<arch>.sha256).
# Any missing, changed or extra file stops the build.
#
# The check runs inside the plugin's own configure step, after the download
# and before the plugin includes the downloaded PDFiumConfig.cmake, so nothing
# from the archive runs or is linked unless it matches. It hooks in where the
# plugin sets PLUGIN_NAME to "printing_plugin" (right after its download).
#
# To update the pin: see README.md in this folder.

set(TIJORI_PDFIUM_VERSION "5200")
set(PDFIUM_VERSION "${TIJORI_PDFIUM_VERSION}" CACHE STRING
    "PDFium used by the printing plugin (pinned, ADR-010)" FORCE)

# Where the .sha256 files are; overridable only for testing this check.
if(NOT DEFINED _TIJORI_PDFIUM_DIR)
  set(_TIJORI_PDFIUM_DIR "${CMAKE_CURRENT_LIST_DIR}")
endif()

function(tijori_verify_pdfium)
  string(REPLACE "windows-" "" arch "${FLUTTER_TARGET_PLATFORM}")
  set(manifest "${_TIJORI_PDFIUM_DIR}/pdfium-win-${arch}.sha256")
  # Where the plugin's download_project() extracts it.
  set(src "${CMAKE_BINARY_DIR}/pdfium-src")
  if(NOT EXISTS "${manifest}")
    message(FATAL_ERROR
      "No pinned hashes for PDFium ${TIJORI_PDFIUM_VERSION} (${arch}).\n"
      "Expected ${manifest}. See windows/pdfium/README.md.")
  endif()

  file(STRINGS "${manifest}" lines REGEX "^[0-9a-f]+  ")
  set(expected "")
  foreach(line IN LISTS lines)
    string(REGEX MATCH "^([0-9a-f]+)  (.+)$" matched "${line}")
    set(hash "${CMAKE_MATCH_1}")
    set(path "${CMAKE_MATCH_2}")
    list(APPEND expected "${path}")
    if(NOT EXISTS "${src}/${path}")
      message(FATAL_ERROR "PDFium download is missing a pinned file: ${path}")
    endif()
    file(SHA256 "${src}/${path}" actual)
    if(NOT actual STREQUAL hash)
      message(FATAL_ERROR
        "PDFium file does not match its pinned hash: ${path}\n"
        "  expected ${hash}\n  got      ${actual}")
    endif()
  endforeach()

  list(LENGTH expected count)
  if(count EQUAL 0)
    message(FATAL_ERROR "No hashes found in ${manifest}")
  endif()
  file(GLOB_RECURSE present RELATIVE "${src}" "${src}/*")
  foreach(path IN LISTS present)
    list(FIND expected "${path}" index)
    if(index EQUAL -1)
      message(FATAL_ERROR "Unexpected file in the PDFium download: ${path}")
    endif()
  endforeach()
  message(STATUS
    "PDFium ${TIJORI_PDFIUM_VERSION} (${arch}): ${count} files match pinned hashes")
endfunction()

function(_tijori_on_plugin_name variable access value)
  if(access STREQUAL "MODIFIED_ACCESS" AND value STREQUAL "printing_plugin")
    tijori_verify_pdfium()
  endif()
endfunction()

variable_watch(PLUGIN_NAME _tijori_on_plugin_name)

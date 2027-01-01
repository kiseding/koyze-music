# Keep the typefaces out of shared Flutter assets and non-desktop packages.
install(FILES
  "${CMAKE_CURRENT_LIST_DIR}/Inter-VF.ttf"
  "${CMAKE_CURRENT_LIST_DIR}/SourceHanSansCN-VF.ttf"
  "${CMAKE_CURRENT_LIST_DIR}/Inter-OFL.txt"
  "${CMAKE_CURRENT_LIST_DIR}/SourceHanSans-OFL.txt"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/fonts"
  COMPONENT Runtime)

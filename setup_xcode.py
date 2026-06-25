#!/usr/bin/env python3
"""
Generates StockWatchlistSwift.xcodeproj from the Swift source files.
Run once from the StockWatchlistSwift/ project root:
    python3 setup_xcode.py
Then open with:
    open StockWatchlistSwift.xcodeproj
"""
import os, json

# Fixed 24-char hex UUIDs for deterministic project file
U = {
    'PROJECT':       'A1B2C3D4E5F6A7B8C9D0E1F2',
    'TARGET':        'B2C3D4E5F6A7B8C9D0E1F2A3',
    'SRC_PHASE':     'C3D4E5F6A7B8C9D0E1F2A3B4',
    'RES_PHASE':     'D4E5F6A7B8C9D0E1F2A3B4C5',
    'FW_PHASE':      'E5F6A7B8C9D0E1F2A3B4C5D6',
    'CL_PROJ':       'F6A7B8C9D0E1F2A3B4C5D6E7',
    'CL_TARGET':     'A7B8C9D0E1F2A3B4C5D6E7F8',
    'CFG_DBG':       'B8C9D0E1F2A3B4C5D6E7F8A9',
    'CFG_REL':       'C9D0E1F2A3B4C5D6E7F8A9B0',
    'CFG_T_DBG':     'D0E1F2A3B4C5D6E7F8A9B0C1',
    'CFG_T_REL':     'E1F2A3B4C5D6E7F8A9B0C1D2',
    'GRP_ROOT':      'F2A3B4C5D6E7F8A9B0C1D2E3',
    'GRP_APP':       'A3B4C5D6E7F8A9B0C1D2E3F4',
    'GRP_PROD':      'B4C5D6E7F8A9B0C1D2E3F4A5',
    'PROD_REF':      'C5D6E7F8A9B0C1D2E3F4A5B6',
    # File refs
    'R_APP':         'D6E7F8A9B0C1D2E3F4A5B6C7',
    'R_STOCKDATA':   'E7F8A9B0C1D2E3F4A5B6C7D8',
    'R_FMPSERVICE':  'F8A9B0C1D2E3F4A5B6C7D8E9',
    'R_VIEWMODEL':   'A9B0C1D2E3F4A5B6C7D8E9F0',
    'R_WATCHLIST':   'B0C1D2E3F4A5B6C7D8E9F0A1',
    'R_SETUPVIEW':   'C1D2E3F4A5B6C7D8E9F0A1B2',
    'R_ADDTICKER':   'D2E3F4A5B6C7D8E9F0A1B2C3',
    'R_FORMAT':      'E3F4A5B6C7D8E9F0A1B2C3D4',
    'R_ASSETS':      'F4A5B6C7D8E9F0A1B2C3D4E5',
    'R_INFOPLIST':   'A5B6C7D8E9F0A1B2C3D4E5F6',
    # Build file refs
    'B_APP':         'B6C7D8E9F0A1B2C3D4E5F6A7',
    'B_STOCKDATA':   'C7D8E9F0A1B2C3D4E5F6A7B8',
    'B_FMPSERVICE':  'D8E9F0A1B2C3D4E5F6A7B8C9',
    'B_VIEWMODEL':   'E9F0A1B2C3D4E5F6A7B8C9D0',
    'B_WATCHLIST':   'F0A1B2C3D4E5F6A7B8C9D0E1',
    'B_SETUPVIEW':   'A1B2C3D4E5F6A7B8C9D0E2F3',
    'B_ADDTICKER':   'B2C3D4E5F6A7B8C9D0E2F3A4',
    'B_FORMAT':      'C3D4E5F6A7B8C9D0E2F3A4B5',
    'B_ASSETS':      'D4E5F6A7B8C9D0E2F3A4B5C6',
    # New files
    'R_COLCONFIG':   'E5F6A7B8C9D0E2F3A4B5C6D7',
    'B_COLCONFIG':   'F6A7B8C9D0E2F3A4B5C6D7E8',
    'R_MANCOLS':     'A7B8C9D0E2F3A4B5C6D7E8F9',
    'B_MANCOLS':     'B8C9D0E2F3A4B5C6D7E8F9A0',
}

# (ref_uid, build_uid, filename)
SWIFT = [
    ('R_APP',        'B_APP',        'StockWatchlistApp.swift'),
    ('R_STOCKDATA',  'B_STOCKDATA',  'StockData.swift'),
    ('R_FMPSERVICE', 'B_FMPSERVICE', 'FMPService.swift'),
    ('R_VIEWMODEL',  'B_VIEWMODEL',  'WatchlistViewModel.swift'),
    ('R_WATCHLIST',  'B_WATCHLIST',  'WatchlistView.swift'),
    ('R_SETUPVIEW',  'B_SETUPVIEW',  'SetupView.swift'),
    ('R_ADDTICKER',  'B_ADDTICKER',  'AddTickerSheet.swift'),
    ('R_COLCONFIG',  'B_COLCONFIG',  'ColumnConfig.swift'),
    ('R_MANCOLS',    'B_MANCOLS',    'ManageColumnsSheet.swift'),
    ('R_FORMAT',     'B_FORMAT',     'Formatters.swift'),
]

def pbxproj():
    u = U
    app_dir = 'StockWatchlistSwift'

    build_files = ''
    for rk, bk, fn in SWIFT:
        build_files += f'\t\t{u[bk]} /* {fn} in Sources */ = {{isa = PBXBuildFile; fileRef = {u[rk]} /* {fn} */; }};\n'
    build_files += f'\t\t{u["B_ASSETS"]} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {u["R_ASSETS"]} /* Assets.xcassets */; }};\n'

    file_refs = ''
    for rk, bk, fn in SWIFT:
        file_refs += f'\t\t{u[rk]} /* {fn} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {fn}; sourceTree = "<group>"; }};\n'
    file_refs += f'\t\t{u["R_ASSETS"]} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};\n'
    file_refs += f'\t\t{u["R_INFOPLIST"]} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};\n'
    file_refs += f'\t\t{u["PROD_REF"]} /* Free Cash Flows.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "Free Cash Flows.app"; sourceTree = BUILT_PRODUCTS_DIR; }};\n'

    group_children = ''
    for rk, bk, fn in SWIFT:
        group_children += f'\t\t\t\t{u[rk]} /* {fn} */,\n'
    group_children += f'\t\t\t\t{u["R_ASSETS"]} /* Assets.xcassets */,\n'
    group_children += f'\t\t\t\t{u["R_INFOPLIST"]} /* Info.plist */,\n'

    src_items = '\n'.join(f'\t\t\t\t{u[bk]} /* {fn} in Sources */,' for rk, bk, fn in SWIFT)

    return f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{build_files}/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{file_refs}/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{u['FW_PHASE']} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = ( );
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{u['GRP_ROOT']} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = ( {u['GRP_APP']} /* {app_dir} */, {u['GRP_PROD']} /* Products */, );
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{u['GRP_APP']} /* {app_dir} */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{group_children}\t\t\t);
\t\t\tpath = {app_dir};
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{u['GRP_PROD']} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = ( {u['PROD_REF']} /* Free Cash Flows.app */, );
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{u['TARGET']} /* StockWatchlistSwift */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {u['CL_TARGET']};
\t\t\tbuildPhases = ( {u['SRC_PHASE']} /* Sources */, {u['FW_PHASE']} /* Frameworks */, {u['RES_PHASE']} /* Resources */, );
\t\t\tbuildRules = ( );
\t\t\tdependencies = ( );
\t\t\tname = StockWatchlistSwift;
\t\t\tproductName = "Free Cash Flows";
\t\t\tproductReference = {u['PROD_REF']};
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{u['PROJECT']} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{ {u['TARGET']} = {{ CreatedOnToolsVersion = 16.0; }}; }};
\t\t\t}};
\t\t\tbuildConfigurationList = {u['CL_PROJ']};
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = ( en, Base, );
\t\t\tmainGroup = {u['GRP_ROOT']};
\t\t\tproductRefGroup = {u['GRP_PROD']};
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = ( {u['TARGET']} /* StockWatchlistSwift */, );
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{u['RES_PHASE']} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = ( {u['B_ASSETS']} /* Assets.xcassets in Resources */, );
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{u['SRC_PHASE']} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{src_items}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t{u['CFG_DBG']} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = ( "DEBUG=1", "$(inherited)", );
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{u['CFG_REL']} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tVALIDATE_PRODUCT = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{u['CFG_T_DBG']} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSET_CATALOG_COMPILER_OPTIMIZATION = space;
\t\t\t\tBUNDLE_DISPLAY_NAME = "Free Cash Flows";
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = StockWatchlistSwift/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "com.harry.StockWatchlistSwift";
\t\t\t\tPRODUCT_NAME = "Free Cash Flows";
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSUPPORTED_PLATFORMS = iphoneos;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = 1;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{u['CFG_T_REL']} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSET_CATALOG_COMPILER_OPTIMIZATION = space;
\t\t\t\tBUNDLE_DISPLAY_NAME = "Free Cash Flows";
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = StockWatchlistSwift/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "com.harry.StockWatchlistSwift";
\t\t\t\tPRODUCT_NAME = "Free Cash Flows";
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSUPPORTED_PLATFORMS = iphoneos;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = 1;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{u['CL_PROJ']} /* Build configuration list for PBXProject "StockWatchlistSwift" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = ( {u['CFG_DBG']} /* Debug */, {u['CFG_REL']} /* Release */, );
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{u['CL_TARGET']} /* Build configuration list for PBXNativeTarget "StockWatchlistSwift" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = ( {u['CFG_T_DBG']} /* Debug */, {u['CFG_T_REL']} /* Release */, );
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {u['PROJECT']} /* Project object */;
}}
"""

def main():
    os.makedirs('StockWatchlistSwift.xcodeproj', exist_ok=True)
    with open('StockWatchlistSwift.xcodeproj/project.pbxproj', 'w') as f:
        f.write(pbxproj())
    print("✅  StockWatchlistSwift.xcodeproj created!")
    print('👉  Open with:  open StockWatchlistSwift.xcodeproj')

if __name__ == '__main__':
    main()

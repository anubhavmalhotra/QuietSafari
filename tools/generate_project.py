#!/usr/bin/env python3
"""Reproduce the checked-in Xcode project without third-party tooling."""
from pathlib import Path
import hashlib
import json
import xml.etree.ElementTree as ET
ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT/'QuietBrowse.xcodeproj'
objects = {}
def ident(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
class Ref(str): pass
def ref(name): return Ref(ident(name))
def add(key, isa, **fields):
    objects[ident(key)] = {'isa':isa, **fields}
    return ref(key)
def file(name, path, typ, source='SOURCE_ROOT'):
    return add(name,'PBXFileReference',lastKnownFileType=typ,path=path,sourceTree=source)
def product(name,path,typ):
    return add(name,'PBXFileReference',explicitFileType=typ,includeInIndex=0,path=path,sourceTree='BUILT_PRODUCTS_DIR')
def bfile(name,f,settings=None):
    return add(name,'PBXBuildFile',fileRef=f,**({'settings':settings} if settings else {}))
def phase(key,typ,files,**extra):
    return add(key,typ,buildActionMask=2147483647,files=files,runOnlyForDeploymentPostprocessing=0,**extra)
def configs(name,settings):
    refs=[]
    for mode in ('Debug','Release'):
        specific={'SWIFT_OPTIMIZATION_LEVEL':'-Onone','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG','DEBUG_INFORMATION_FORMAT':'dwarf'} if mode=='Debug' else {'SWIFT_OPTIMIZATION_LEVEL':'-O','DEBUG_INFORMATION_FORMAT':'dwarf-with-dsym'}
        refs.append(add(name+mode,'XCBuildConfiguration',buildSettings={**settings,**specific},name=mode))
    return add(name+'ConfigList','XCConfigurationList',buildConfigurations=refs,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
def group(name,children,display=None):
    return add(name,'PBXGroup',children=children,sourceTree='<group>',**({'name':display} if display else {}))
common={'SDKROOT':'macosx','MACOSX_DEPLOYMENT_TARGET':'13.0','SWIFT_VERSION':'5.0','CLANG_ENABLE_MODULES':'YES','ENABLE_USER_SCRIPT_SANDBOXING':'YES','MARKETING_VERSION':'1.0','CURRENT_PROJECT_VERSION':'15','QUIET_BASE_ID':'dev.tryzeus.quietsafari','QUIET_RULE_GROUP':'$(DEVELOPMENT_TEAM).$(QUIET_BASE_ID).rules','CODE_SIGN_STYLE':'Automatic','ENABLE_HARDENED_RUNTIME':'YES'}
project_config=configs('Project',common)
app_swift=file('AppSwift','App/QuietBrowseApp.swift','sourcecode.swift')
dashboard=file('Dashboard','App/Dashboard.swift','sourcecode.swift')
store=file('RuleStore','Extensions/Shared/RuleStore.swift','sourcecode.swift')
updates=file('FilterUpdates','App/FilterUpdates.swift','sourcecode.swift')
notices=file('Notices','Filters/SOURCES.md','text')
app_privacy=file('AppPrivacy','App/PrivacyInfo.xcprivacy','text.xml')
ext_privacy=file('ExtPrivacy','Extensions/Shared/PrivacyInfo.xcprivacy','text.xml')
app_info=file('AppInfo','App/Info.plist','text.plist.xml')
app_assets=file('AppAssets','App/Assets.xcassets','folder.assetcatalog')
metadata=file('Metadata','App/rules-metadata.json','text.json')
app_ent=file('AppEnt','App/QuietBrowse.entitlements','text.plist.entitlements')
handler=file('Handler','Extensions/Shared/ActionRequestHandler.swift','sourcecode.swift')
ext_ent=file('ExtEnt','Extensions/Shared/ContentBlocker.entitlements','text.plist.entitlements')
appkit=file('AppKit','System/Library/Frameworks/AppKit.framework','wrapper.framework','SDKROOT')
app_prod=product('AppProduct','QuietBrowse.app','wrapper.application')
app_group=group('AppGroup',[app_swift,dashboard,updates,app_assets,metadata,notices,app_privacy,app_info,app_ent],'App')
shared_group=group('SharedGroup',[handler,store,ext_privacy,ext_ent,appkit],'Shared')
ext_groups=[shared_group]; products=[app_prod]; targets=[]; embed=[]; dependencies=[]
# Preserve Safari's existing .ads approval. The single plug-in serves both categories.
for title,slug in [('Ads','ads')]:
    name='QuietBrowse'+title
    prod=product(title+'Product',name+'.appex','wrapper.app-extension'); products.append(prod)
    plist=file(title+'Info','Extensions/'+title+'/Info.plist','text.plist.xml')
    rules=file(title+'Rules','Extensions/'+title+'/blockerList.json','text.json')
    ext_groups.append(group(title+'Group',[plist,rules],title))
    privacy_rules=file('PrivacyRules','Extensions/Privacy/blockerList.json','text.json')
    ext_groups.append(group('PrivacyGroup',[privacy_rules],'Privacy'))
    sources=phase(title+'Sources','PBXSourcesBuildPhase',[bfile(title+'HandlerBuild',handler),bfile(title+'StoreBuild',store)])
    resources=phase(title+'Resources','PBXResourcesBuildPhase',[bfile(title+'PrivacyBuild',ext_privacy)])
    combine=add('MergeFilters','PBXShellScriptBuildPhase',buildActionMask=2147483647,files=[],name='Assemble Safari rules',
        inputPaths=['$(SRCROOT)/tools/combine_rules.sh','$(SRCROOT)/Extensions/Ads/blockerList.json','$(SRCROOT)/Extensions/Privacy/blockerList.json'],
        outputPaths=['$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/blockerList.json'],
        runOnlyForDeploymentPostprocessing=0,shellPath='/bin/bash',
        shellScript='/bin/bash "$SCRIPT_INPUT_FILE_0" "$SCRIPT_INPUT_FILE_1" "$SCRIPT_INPUT_FILE_2" "$SCRIPT_OUTPUT_FILE_0"')
    # Safari's macOS extension bootstrap needs the AppKit PlugInKit subsystem.
    frameworks=phase(title+'Frameworks','PBXFrameworksBuildPhase',[bfile(title+'AppKitBuild',appkit)])
    cfg=configs(title,{'PRODUCT_NAME':name,'PRODUCT_BUNDLE_IDENTIFIER':'$(QUIET_BASE_ID).'+slug,'INFOPLIST_FILE':'Extensions/'+title+'/Info.plist','GENERATE_INFOPLIST_FILE':'NO','CODE_SIGN_ENTITLEMENTS':'Extensions/Shared/ContentBlocker.entitlements','SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/../Frameworks','@executable_path/../../../../Frameworks']})
    target=add(title+'Target','PBXNativeTarget',buildConfigurationList=cfg,buildPhases=[sources,frameworks,resources,combine],buildRules=[],dependencies=[],name=name,productName=name,productReference=prod,productType='com.apple.product-type.app-extension'); targets.append(target)
    proxy=add(title+'Proxy','PBXContainerItemProxy',containerPortal=ref('Project'),proxyType=1,remoteGlobalIDString=target,remoteInfo=name)
    dependencies.append(add(title+'Dependency','PBXTargetDependency',target=target,targetProxy=proxy))
    embed.append(bfile(title+'Embed',prod,{'ATTRIBUTES':['RemoveHeadersOnCopy','CodeSignOnCopy']}))
app_sources=phase('AppSources','PBXSourcesBuildPhase',[bfile('AppSwiftBuild',app_swift),bfile('DashboardBuild',dashboard),bfile('StoreBuild',store),bfile('UpdatesBuild',updates)])
app_resources=phase('AppResources','PBXResourcesBuildPhase',[bfile('AppAssetsBuild',app_assets),bfile('MetadataBuild',metadata),bfile('NoticeBuild',notices),bfile('AppPrivacyBuild',app_privacy)])
app_frameworks=phase('AppFrameworks','PBXFrameworksBuildPhase',[])
app_embed=phase('AppEmbed','PBXCopyFilesBuildPhase',embed,dstPath='',dstSubfolderSpec=13,name='Embed App Extensions')
app_config=configs('App',{'PRODUCT_NAME':'QuietBrowse','PRODUCT_BUNDLE_IDENTIFIER':'$(QUIET_BASE_ID)','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','GENERATE_INFOPLIST_FILE':'YES','INFOPLIST_FILE':'App/Info.plist','INFOPLIST_KEY_CFBundleDisplayName':'QuietBrowse','INFOPLIST_KEY_LSApplicationCategoryType':'public.app-category.utilities','CODE_SIGN_ENTITLEMENTS':'App/QuietBrowse.entitlements','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/../Frameworks']})
app_target=add('AppTarget','PBXNativeTarget',buildConfigurationList=app_config,buildPhases=[app_sources,app_frameworks,app_resources,app_embed],buildRules=[],dependencies=dependencies,name='QuietBrowse',productName='QuietBrowse',productReference=app_prod,productType='com.apple.product-type.application')
product_group=group('Products',products,'Products')
main_group=group('MainGroup',[app_group,group('ExtensionsGroup',ext_groups,'Extensions'),product_group])
add('Project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastSwiftUpdateCheck':1600,'LastUpgradeCheck':1600,'TargetAttributes':{str(t):{'CreatedOnToolsVersion':'16.0'} for t in [app_target,*targets]}},buildConfigurationList=project_config,compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings=0,knownRegions=['en','Base'],mainGroup=main_group,productRefGroup=product_group,projectDirPath='',projectRoot='',targets=[app_target,*targets])
def serialize(v,depth=0):
    ind='\t'*depth
    if isinstance(v,Ref): return str(v)
    if isinstance(v,str): return json.dumps(v,ensure_ascii=True)
    if isinstance(v,int): return str(v)
    if isinstance(v,list): return '(\n'+''.join(ind+'\t'+serialize(x,depth+1)+',\n' for x in v)+ind+')'
    if isinstance(v,dict): return '{\n'+''.join(ind+'\t'+json.dumps(k)+' = '+serialize(x,depth+1)+';\n' for k,x in v.items())+ind+'}'
    raise TypeError(v)
root={'archiveVersion':1,'classes':{},'objectVersion':56,'objects':objects,'rootObject':ref('Project')}
PROJECT.mkdir(exist_ok=True)
(PROJECT/'project.pbxproj').write_text('// !$*UTF8*$!\n'+serialize(root)+'\n')
scheme=f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
  <BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="QuietBrowse.app" BlueprintName="QuietBrowse" ReferencedContainer="container:QuietBrowse.xcodeproj"/></BuildActionEntry></BuildActionEntries>
 </BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"/>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="QuietBrowse.app" BlueprintName="QuietBrowse" ReferencedContainer="container:QuietBrowse.xcodeproj"/></BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="QuietBrowse.app" BlueprintName="QuietBrowse" ReferencedContainer="container:QuietBrowse.xcodeproj"/></BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>'''
path=PROJECT/'xcshareddata/xcschemes/QuietBrowse.xcscheme'; path.parent.mkdir(parents=True,exist_ok=True); path.write_text(scheme+'\n')

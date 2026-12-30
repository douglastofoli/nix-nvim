{lib}: let
  inherit
    (lib)
    concatLists
    concatMapStringsSep
    concatStringsSep
    filter
    isAttrs
    mapAttrsToList
    ;

  isPluginConfig = cfg:
    isAttrs cfg
    && (
      cfg ? pluginNames
      || cfg ? extraLua
      || cfg ? keymaps
      || cfg ? extraPackageNames
      || cfg ? extraVim
    );

  # Each plugin keeps its path in the tree (e.g. "ui.dracula") as modulePath.
  flattenPluginTree = let
    go = path: attrs:
      if isPluginConfig attrs
      then [(attrs // {modulePath = concatStringsSep "." path;})]
      else if isAttrs attrs
      then concatLists (mapAttrsToList (name: go (path ++ [name])) attrs)
      else [];
  in
    go [];

  enabledPlugins = pluginTree: filter (p: p.enable or true) (flattenPluginTree pluginTree);

  collectField = field: plugins: map (p: p.${field} or null) plugins;

  # Each snippet gets its own scope and is isolated from the others' errors.
  pluginsLua = plugins: let
    load = p: ''
      NixNvim.load_plugin(${builtins.toJSON p.modulePath}, function()
      ${p.extraLua}
      end)
    '';
  in
    concatMapStringsSep "\n" load (filter (p: (p.extraLua or "") != "") plugins);
in {
  inherit
    isPluginConfig
    flattenPluginTree
    enabledPlugins
    collectField
    pluginsLua
    ;
}

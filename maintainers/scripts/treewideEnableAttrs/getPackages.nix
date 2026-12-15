let
  lib = import ../../../lib;
in
{
  attrs,
  # whether to filter out unfree packages
  unfree ? false,
}:
let
  topLevelDrvsWithPositons =
    import ../../.. { config.allowAliases = false; }
    |> lib.filterAttrs (
      _: v: (builtins.tryEval v).success && lib.isDerivation v && lib.all (x: lib.hasAttr x v) attrs
    )
    |> lib.mapAttrs (
      _: v: {
        drv = v;
        pos =
          v.meta.position or "zzzzzzzzzzzzzzzzzzz"
          |> lib.splitString ":"
          |> lib.head
          |> lib.removePrefix ((toString ../../..) + "/");
      }
    );

  # mapping of meta.position to a list of {drv; attrname;} of all drvs in that file
  topLevelDrvPositonsDrvsWithNames =
    topLevelDrvsWithPositons
    |> lib.mapAttrsToList (
      name: value: {
        ${value.pos} = {
          inherit name;
          inherit (value) drv;
        };
      }
    )
    |> lib.zipAttrs;
in
topLevelDrvPositonsDrvsWithNames
|> lib.filterAttrs (_: lib.all (w: lib.all (x: !w.drv.${x}) attrs && !w.drv.meta.unsupported))
|> lib.filterAttrs (_: v: unfree || lib.all (w: !(w.drv.meta.unfree or true)) v)
|> lib.mapAttrs (_: map (v: v.name))
|> lib.attrsToList

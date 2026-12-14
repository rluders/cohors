@tool
extends RefCounted
## The only list of node types the Cohors editor plugin registers (C-21, registration part; M0-07).
##
## A task that adds a public node type appends one row here; nothing else names registered types.
## Row keys:
##   name   (String)  type name shown in the Add Node dialog
##   base   (String)  built-in base class, e.g. "Node3D"
##   script (String)  res:// path of the type's script
##   icon   (String)  res:// path of a Texture2D, or "" for none
## Prototype types are not registered: the tasks that replace them add their own rows (M1–M6).

const TYPES: Array[Dictionary] = []

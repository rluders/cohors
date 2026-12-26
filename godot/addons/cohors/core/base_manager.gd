@tool
@icon("res://addons/cohors/icons/manager.svg")
extends Node
class_name BaseManager
## Base class for managers that live under a world node (SelectionManager, CommandManager, VisionManager);
## it gives subclasses a shared lifecycle.

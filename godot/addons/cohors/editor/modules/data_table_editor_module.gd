@tool
extends EditorModule
## The "Data" page of the Cohors main screen (#411): a table of every CatalogEntry, BuildingDefinition
## or AbilityDefinition in the project, edited in place (DataTableModel). It adds nothing else to the editor.

const DataTablePage := preload("res://addons/cohors/editor/modules/data_table_page.gd")


func id() -> StringName:
	return &"data_table"


func main_screen_page() -> Control:
	return DataTablePage.new()


func main_screen_title() -> String:
	return "Data"

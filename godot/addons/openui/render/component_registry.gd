## The built-in OpenUI component name -> renderer table. Each reconciler copies it, so
## `reconciler.register(name, component)` customises one surface without global state.
class_name OUIComponentRegistry
extends RefCounted


static func defaults() -> Dictionary:
	var switches := OUIFormComponents.ToggleGroup.new()
	switches.use_switch = true
	switches.component_type = "switch"
	return {
		# layout
		"Stack": OUILayoutComponents.Stack.new(),
		"Card": OUILayoutComponents.Card.new(),
		"Separator": OUILayoutComponents.SeparatorLine.new(),
		"Tabs": OUILayoutComponents.Tabs.new(),
		"TabItem": OUILayoutComponents.TabItem.new(),
		"Accordion": OUILayoutComponents.Accordion.new(),
		"AccordionItem": OUILayoutComponents.AccordionItem.new(),
		# content
		"TextContent": OUIContentComponents.TextContent.new(),
		"Label": OUIContentComponents.FieldLabel.new(),
		"CardHeader": OUIContentComponents.CardHeader.new(),
		"Callout": OUIContentComponents.Callout.new(),
		"Image": OUIContentComponents.ImageView.new(),
		"Tag": OUIContentComponents.Tag.new(),
		"TagBlock": OUIContentComponents.TagBlock.new(),
		"Metric": OUIContentComponents.Metric.new(),
		"ProgressBar": OUIContentComponents.ProgressBarView.new(),
		"Table": OUITableComponents.Table.new(),
		# charts
		"BarChart": OUIChartView.BarChart.new(),
		"LineChart": OUIChartView.LineChart.new(),
		"PieChart": OUIChartView.PieChart.new(),
		# forms
		"Form": OUIFormComponents.Form.new(),
		"FormControl": OUIFormComponents.FormControl.new(),
		"Input": OUIFormComponents.InputField.new(),
		"TextArea": OUIFormComponents.TextAreaField.new(),
		"Select": OUIFormComponents.SelectField.new(),
		"Slider": OUIFormComponents.SliderField.new(),
		"CheckBoxGroup": OUIFormComponents.ToggleGroup.new(),
		"SwitchGroup": switches,
		"RadioGroup": OUIFormComponents.RadioGroupField.new(),
		# buttons
		"Button": OUIButtonComponents.ButtonView.new(),
		"Buttons": OUIButtonComponents.ButtonRow.new(),
	}

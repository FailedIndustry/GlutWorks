-- The city's money, as an item: one merging stack in the holder's inventory. The character money
-- methods are wrapped onto it in the cityeconomy plugin's sh_plugin.lua. The model is the one
-- gr_money drops use (gr.currency.model), so a dropped stack and a /DropMoney pile look the same.

local singular = gr.currency.singular or "token"

ITEM.name = singular:sub(1, 1):upper() .. singular:sub(2)
ITEM.description = "A city token. Money you can hold: it can be carried, stored, dropped and taken like anything else."
ITEM.model = Model(gr.currency.model)
ITEM.width = 1
ITEM.height = 1
ITEM.stackLimit = 100000
ITEM.stackStep = 1
ITEM.stackUnit = ""
ITEM.noBusiness = true
-- Weightless for the datapad's carry weights (datapad/sh_carry.lua reads carryWeight first).
ITEM.carryWeight = 0
